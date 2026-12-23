from datetime import timedelta, datetime, time, timezone
from decimal import Decimal
from typing import Optional

from fastapi import APIRouter, HTTPException, Depends
from pydantic import BaseModel, Field
from auth.security import get_current_user_id
from profiling.router import dashboard, active_cycle, lock_user
from profiling.insights import forecast_if_available
from psycopg.rows import dict_row
import os
import logging
from threading import Lock

from auth.database import get_connection
import firebase_admin
from firebase_admin import credentials, messaging

_firebase_lock = Lock()
MY = timezone(timedelta(hours=8))


def require_owner(user_id: int, signed_in: int = Depends(get_current_user_id)):
    if user_id != signed_in:
        raise HTTPException(403, "Access denied")


router = APIRouter(
    prefix="/notifications",
    tags=["Notifications"],
    dependencies=[Depends(require_owner)],
)


def send_push_notification(fcm_token: Optional[str], user_id: int) -> str:
    """Send a push notification via Firebase Cloud Messaging."""
    if not fcm_token:
        return "no_device"
    try:
        with _firebase_lock:
            if not firebase_admin._apps:
                key = os.getenv("GOOGLE_APPLICATION_CREDENTIALS", "firebase-key.json")
                if not os.path.isfile(key):
                    return "not_configured"
                firebase_admin.initialize_app(credentials.Certificate(key))
        message = messaging.Message(
            notification=messaging.Notification(
                title="DuitSense", body="Open Alerts to review your plan."
            ),
            data={"user_id": str(user_id)},
            token=fcm_token,
        )
        messaging.send(message)
        return "accepted_by_fcm"
    except messaging.UnregisteredError:
        with get_connection() as conn:
            conn.execute(
                "UPDATE notification_preferences SET fcm_token=NULL WHERE user_id=%s AND fcm_token=%s",
                (user_id, fcm_token),
            )
        return "unregistered"
    except Exception:
        logging.warning("Firebase delivery failed")
        return "failed"


def _is_in_quiet_hours(
    now_local: time,
    quiet_start: Optional[time],
    quiet_end: Optional[time],
) -> bool:
    """Return True if now_local falls inside the user's quiet hours window."""
    if not quiet_start or not quiet_end:
        return False
    if quiet_start <= quiet_end:
        return quiet_start <= now_local <= quiet_end
    # Handles overnight windows (e.g., 22:00 to 07:00)
    return now_local >= quiet_start or now_local <= quiet_end


class NotificationPrefsUpdate(BaseModel):
    limit: bool = True
    bills: bool = True
    forecast: bool = True
    anomaly: bool = True
    quiet_start: time | None = None
    quiet_end: time | None = None


class FcmTokenUpdate(BaseModel):
    fcm_token: str | None = Field(min_length=1, max_length=4096)


@router.get("/{user_id}")
def get_notifications(user_id: int):
    """Fetch notification history for a user."""
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id, type, priority, message, sent_at, read_at
                FROM notifications
                WHERE user_id = %s
                ORDER BY sent_at DESC
                LIMIT 50
                """,
                (user_id,),
            )
            rows = cur.fetchall()
    return [
        {
            "id": r[0],
            "type": r[1],
            "priority": r[2],
            "message": r[3],
            "sent_at": r[4].isoformat() if r[4] else None,
            "read_at": r[5].isoformat() if r[5] else None,
        }
        for r in rows
    ]


@router.put("/{user_id}/prefs")
def update_preferences(user_id: int, payload: NotificationPrefsUpdate):
    """Quiet times use Malaysia wall time. Omit both to preserve them."""
    update_hours = bool({"quiet_start", "quiet_end"} & payload.model_fields_set)
    if (payload.quiet_start is None) != (payload.quiet_end is None) or any(
        t and t.tzinfo for t in (payload.quiet_start, payload.quiet_end)
    ):
        raise HTTPException(422, "Use a pair of local times or clear both")
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT user_id FROM app_user WHERE user_id = %s", (user_id,))
            if not cur.fetchone():
                raise HTTPException(status_code=404, detail="User not found")

            cur.execute(
                """
                INSERT INTO notification_preferences (user_id, notif_prefs, updated_at)
                VALUES (%s, %s::jsonb, now())
                ON CONFLICT (user_id)
                DO UPDATE SET notif_prefs = EXCLUDED.notif_prefs, updated_at = now()
                """,
                (
                    user_id,
                    payload.model_dump_json(exclude={"quiet_start", "quiet_end"}),
                ),
            )
            if update_hours:
                cur.execute(
                    "UPDATE notification_preferences SET quiet_start=%s,quiet_end=%s WHERE user_id=%s",
                    (payload.quiet_start, payload.quiet_end, user_id),
                )
        conn.commit()
    return {"status": "preferences_updated"}


@router.post("/{user_id}/check")
def check_and_generate_alerts(user_id: int):
    """
    Core Smart Notification engine aligned with PostgreSQL schema:
    Uses app_user, notification_preferences, pay_cycle, user_profile, expense, bill, forecasts, notifications.
    """
    now = datetime.now(MY)
    today = now.date()
    now_local = now.time()
    alerts_to_create = []
    created = []

    with get_connection() as conn:
        with conn.cursor() as cur:
            lock_user(cur, user_id)
            with conn.cursor(row_factory=dict_row) as reader:
                cycle = active_cycle(reader, user_id)
                plan = dashboard(reader, user_id, cycle)
            cycle_id = cycle["cycle_id"]
            spending_type = plan["spending_type"] or "balanced"

            # 2. Fetch notification preferences, quiet hours & fcm_token
            cur.execute(
                """
                SELECT notif_prefs, quiet_start, quiet_end, fcm_token
                FROM notification_preferences
                WHERE user_id = %s
                """,
                (user_id,),
            )
            np_row = cur.fetchone()
            if np_row:
                notif_prefs, quiet_start, quiet_end, fcm_token = np_row
            else:
                notif_prefs, quiet_start, quiet_end, fcm_token = None, None, None, None

            prefs = notif_prefs or {
                "limit": True,
                "bills": True,
                "forecast": True,
                "anomaly": True,
            }
            in_quiet_hours = _is_in_quiet_hours(now_local, quiet_start, quiet_end)
            persona = (spending_type or "balanced").lower()

            # 5. Check which alert types were already sent today (anti-spam)
            cur.execute(
                """
                SELECT DISTINCT type FROM notifications
                WHERE user_id = %s AND (sent_at AT TIME ZONE 'Asia/Kuala_Lumpur')::date = %s
                """,
                (user_id, today),
            )
            sent_today = {row[0] for row in cur.fetchall()}

            # 6. Rule 1: Daily Spending Limit Alert
            if prefs.get("limit", True) and "limit" not in sent_today:
                safe_daily_limit = Decimal(plan["safe_daily_limit_cents"]) / 100
                spent_today = Decimal(plan["non_bill_today_cents"]) / 100

                if spent_today > 0 and spent_today >= safe_daily_limit:
                    if persona == "impulsive":
                        msg = (
                            f"Stop and review: you've spent RM{spent_today:.2f} today, passing your "
                            f"RM{safe_daily_limit:.2f} limit. Try pausing non-essential spending until tomorrow."
                        )
                    elif persona == "saver":
                        msg = (
                            f"Gentle reminder: today's spending (RM{spent_today:.2f}) went slightly past "
                            f"your RM{safe_daily_limit:.2f} daily target. Review your plan before spending more."
                        )
                    else:
                        msg = (
                            f"You have spent RM{spent_today:.2f} today, exceeding your safe daily limit "
                            f"of RM{safe_daily_limit:.2f}."
                        )
                    alerts_to_create.append(("limit", "urgent", msg))

                elif safe_daily_limit > 0 and spent_today >= safe_daily_limit * Decimal(
                    "0.8"
                ):
                    if persona == "impulsive":
                        msg = (
                            f"Heads up: you've hit 80%+ of your daily budget (RM{spent_today:.2f} / "
                            f"RM{safe_daily_limit:.2f}). Hold off on extras today!"
                        )
                    else:
                        msg = (
                            f"Heads up: you've used RM{spent_today:.2f} of your "
                            f"RM{safe_daily_limit:.2f} safe daily limit today."
                        )
                    alerts_to_create.append(("limit", "info", msg))

            # 7. Rule 2: Upcoming Bills Due Within 3 Days
            if prefs.get("bills", True) and "bill" not in sent_today:
                bill = next(
                    (
                        item
                        for item in plan["upcoming_bills"]
                        if (item["due_date"] - today).days <= 3
                    ),
                    None,
                )
                if bill:
                    b_name = bill["name"]
                    b_amount = Decimal(bill["amount_cents"]) / 100
                    b_due = bill["due_date"]
                    days_to_due = (b_due - today).days
                    when = "today" if days_to_due == 0 else f"in {days_to_due} day(s)"
                    if days_to_due < 0:
                        when = f"{-days_to_due} day(s) overdue"
                    alerts_to_create.append(
                        (
                            "bill",
                            "urgent" if days_to_due <= 1 else "info",
                            f"{b_name} (RM{b_amount:.2f}) is {when}."
                            if days_to_due < 0
                            else f"Upcoming bill: {b_name} (RM{b_amount:.2f}) is due {when}.",
                        )
                    )

            # 8. Rule 3: Forecast Shortfall Alert
            if prefs.get("forecast", True) and "forecast" not in sent_today:
                forecast = forecast_if_available(plan["forecast_inputs"])
                if forecast and not forecast["will_last"]:
                    proj = Decimal(forecast["projected_balance_cents"]) / 100
                    if persona == "impulsive":
                        msg = (
                            f"Forecast warning: at your current pace, you're projected to run short "
                            f"before payday (RM{proj:.2f}). Cut back on wants this week to stay on track."
                        )
                    elif persona == "saver":
                        msg = (
                            f"Forecast note: your balance is projected at RM{proj:.2f} by payday. "
                            f"A small tweak now will keep your usual savings streak intact."
                        )
                    else:
                        msg = (
                            f"Forecast warning: at your current pace, your balance may run short "
                            f"before payday (projected: RM{proj:.2f})."
                        )
                    alerts_to_create.append(("forecast", "urgent", msg))

            # 9. Rule 4: Anomaly Detection (single expense > 2.5x user's average)
            if prefs.get("anomaly", True) and "anomaly" not in sent_today:
                cur.execute(
                    """
                    SELECT AVG(amount) FROM expense
                    WHERE user_id = %s AND cycle_id = %s AND source IS DISTINCT FROM 'BILL' AND expense_date < %s
                    """,
                    (user_id, cycle_id, today),
                )
                avg_row = cur.fetchone()
                avg_amount = avg_row[0] if avg_row and avg_row[0] else None

                if avg_amount:
                    cur.execute(
                        """
                        SELECT amount FROM expense
                        WHERE user_id = %s AND cycle_id = %s AND source IS DISTINCT FROM 'BILL' AND expense_date = %s
                          AND amount > %s
                        ORDER BY amount DESC
                        LIMIT 1
                        """,
                        (user_id, cycle_id, today, avg_amount * Decimal("2.5")),
                    )
                    unusual = cur.fetchone()
                    if unusual:
                        amount = unusual[0]
                        alerts_to_create.append(
                            (
                                "anomaly",
                                "urgent",
                                f"Unusual spending detected: RM{amount:.2f} is much higher than your usual average (RM{avg_amount:.2f}).",
                            )
                        )

            # 10. Quiet Hours filter
            final_alerts = [
                (n_type, priority, message)
                for n_type, priority, message in alerts_to_create
                if not (in_quiet_hours and priority == "info")
            ]

            # 11. Save generated alerts in DB
            for n_type, priority, message in final_alerts:
                cur.execute(
                    """
                    INSERT INTO notifications (user_id, type, priority, message, sent_at)
                    VALUES (%s, %s, %s, %s, %s)
                    RETURNING id, type, priority, message, sent_at
                    """,
                    (user_id, n_type, priority, message, now.astimezone(timezone.utc)),
                )
                row = cur.fetchone()
                created.append(
                    {
                        "id": row[0],
                        "type": row[1],
                        "priority": row[2],
                        "message": row[3],
                        "sent_at": row[4].isoformat(),
                    }
                )

        conn.commit()

    # 12. Send FCM push notifications only after DB commit succeeds
    push_status = "quiet_hours" if in_quiet_hours else "no_new_alerts"
    if created and not in_quiet_hours:
        push_status = send_push_notification(fcm_token, user_id)

    return {
        "in_quiet_hours": in_quiet_hours,
        "push_status": push_status,
        "spending_type": persona,
        "created_count": len(created),
        "notifications": created,
    }


@router.post("/{user_id}/fcm-token")
def save_fcm_token(user_id: int, payload: FcmTokenUpdate):
    """Save the device's Firebase Cloud Messaging token in notification_preferences."""
    with get_connection() as conn:
        with conn.cursor() as cur:
            lock_user(cur, user_id)
            if payload.fcm_token:
                cur.execute(
                    "UPDATE notification_preferences SET fcm_token=NULL WHERE fcm_token=%s AND user_id<>%s",
                    (payload.fcm_token, user_id),
                )
            cur.execute(
                """
                INSERT INTO notification_preferences (user_id, fcm_token, updated_at)
                VALUES (%s, %s, now())
                ON CONFLICT (user_id)
                DO UPDATE SET fcm_token = EXCLUDED.fcm_token, updated_at = now()
                """,
                (user_id, payload.fcm_token),
            )
        conn.commit()
    return {"status": "token_saved"}

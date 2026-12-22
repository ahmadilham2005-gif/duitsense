from datetime import date, datetime, timezone
from decimal import Decimal
from typing import Optional
from uuid import UUID

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

from auth.database import get_connection

router = APIRouter(prefix="/notifications", tags=["Notifications"])


class NotificationPrefsUpdate(BaseModel):
    limit: bool = True
    bills: bool = True
    forecast: bool = True
    anomaly: bool = True
    quiet_start: Optional[str] = None  # e.g. "23:00"
    quiet_end: Optional[str] = None    # e.g. "07:00"


@router.get("/{user_id}")
def get_notifications(user_id: UUID):
    """Get a user's notification history (newest first)."""
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id, type, priority, message, sent_at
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
        }
        for r in rows
    ]


@router.put("/{user_id}/prefs")
def update_preferences(user_id: UUID, prefs: NotificationPrefsUpdate):
    """Update notification preferences and quiet hours."""
    prefs_json = {
        "limit": prefs.limit,
        "bills": prefs.bills,
        "forecast": prefs.forecast,
        "anomaly": prefs.anomaly,
    }
    with get_connection() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                UPDATE profiles
                SET notif_prefs = %s::jsonb,
                    quiet_start = %s,
                    quiet_end = %s
                WHERE id = %s
                RETURNING id
                """,
                (
                    str(prefs_json).replace("'", '"').replace("True", "true").replace("False", "false"),
                    prefs.quiet_start,
                    prefs.quiet_end,
                    user_id,
                ),
            )
            if not cur.fetchone():
                raise HTTPException(status_code=404, detail="User profile not found")
        conn.commit()

    return {"status": "updated", "notif_prefs": prefs_json}


@router.post("/{user_id}/check")
def check_and_generate_alerts(user_id: UUID):
    """
    Core Smart Notification engine:
    Checks daily limit, upcoming bills, forecast shortfall, and spending anomalies.
    Skips alert types disabled by the user or already sent today (anti-spam).
    """
    today = date.today()
    alerts_to_create = []

    with get_connection() as conn:
        with conn.cursor() as cur:
            # 1. Fetch user profile & preferences
            cur.execute(
                """
                SELECT current_balance, protected_savings, next_payday, notif_prefs
                FROM profiles
                WHERE id = %s
                """,
                (user_id,),
            )
            profile = cur.fetchone()
            if not profile:
                raise HTTPException(status_code=404, detail="User profile not found")

            current_balance, protected_savings, next_payday, notif_prefs = profile
            prefs = notif_prefs or {"limit": True, "bills": True, "forecast": True, "anomaly": True}

            # 2. Check which alert types were already sent today (anti-spam)
            cur.execute(
                """
                SELECT DISTINCT type FROM notifications
                WHERE user_id = %s AND sent_at::date = %s
                """,
                (user_id, today),
            )
            sent_today = {row[0] for row in cur.fetchall()}

            # 3. Rule 1: Daily Spending Limit Alert
            if prefs.get("limit", True) and "limit" not in sent_today and next_payday:
                days_left = max((next_payday - today).days, 1)
                spendable = max((current_balance or Decimal(0)) - (protected_savings or Decimal(0)), Decimal(0))
                safe_daily_limit = spendable / days_left

                cur.execute(
                    """
                    SELECT COALESCE(SUM(amount), 0) FROM expenses
                    WHERE user_id = %s AND spent_at::date = %s
                    """,
                    (user_id, today),
                )
                spent_today = cur.fetchone()[0]

                if safe_daily_limit > 0 and spent_today >= safe_daily_limit:
                    alerts_to_create.append(
                        (
                            "limit",
                            "urgent",
                            f"You have spent RM{spent_today:.2f} today, exceeding your safe daily limit of RM{safe_daily_limit:.2f}.",
                        )
                    )
                elif safe_daily_limit > 0 and spent_today >= safe_daily_limit * Decimal("0.8"):
                    alerts_to_create.append(
                        (
                            "limit",
                            "info",
                            f"Heads up: you've used RM{spent_today:.2f} of your RM{safe_daily_limit:.2f} safe daily limit today.",
                        )
                    )

            # 4. Rule 2: Upcoming Bills Due Within 3 Days
            if prefs.get("bills", True) and "bill" not in sent_today:
                cur.execute(
                    """
                    SELECT name, amount, due_date FROM bills
                    WHERE user_id = %s AND is_paid = false
                      AND due_date BETWEEN %s AND (%s + interval '3 days')
                    ORDER BY due_date ASC
                    LIMIT 1
                    """,
                    (user_id, today, today),
                )
                bill = cur.fetchone()
                if bill:
                    b_name, b_amount, b_due = bill
                    days_to_due = (b_due - today).days
                    when = "today" if days_to_due == 0 else f"in {days_to_due} day(s)"
                    alerts_to_create.append(
                        (
                            "bill",
                            "urgent" if days_to_due <= 1 else "info",
                            f"Upcoming bill: {b_name} (RM{b_amount:.2f}) is due {when}.",
                        )
                    )

            # 5. Rule 3: Forecast Shortfall Alert (from Ammar's forecasts table)
            if prefs.get("forecast", True) and "forecast" not in sent_today:
                cur.execute(
                    """
                    SELECT will_last, projected_balance FROM forecasts
                    WHERE user_id = %s
                    ORDER BY created_at DESC
                    LIMIT 1
                    """,
                    (user_id,),
                )
                forecast = cur.fetchone()
                if forecast and forecast[0] is False:
                    proj = forecast[1] or Decimal(0)
                    alerts_to_create.append(
                        (
                            "forecast",
                            "urgent",
                            f"Forecast warning: at your current pace, your balance may run short before payday (projected: RM{proj:.2f}).",
                        )
                    )

            # 6. Rule 4: Anomaly Detection (single expense > 2.5x user's average)
            if prefs.get("anomaly", True) and "anomaly" not in sent_today:
                cur.execute(
                    """
                    SELECT AVG(amount) FROM expenses
                    WHERE user_id = %s AND spent_at::date < %s
                    """,
                    (user_id, today),
                )
                avg_row = cur.fetchone()
                avg_amount = avg_row[0] if avg_row and avg_row[0] else None

                if avg_amount:
                    cur.execute(
                        """
                        SELECT merchant, amount FROM expenses
                        WHERE user_id = %s AND spent_at::date = %s
                          AND amount > %s
                        ORDER BY amount DESC
                        LIMIT 1
                        """,
                        (user_id, today, avg_amount * Decimal("2.5")),
                    )
                    unusual = cur.fetchone()
                    if unusual:
                        merchant, amount = unusual
                        label = merchant or "a transaction"
                        alerts_to_create.append(
                            (
                                "anomaly",
                                "urgent",
                                f"Unusual spending detected: RM{amount:.2f} at {label} is much higher than your usual average (RM{avg_amount:.2f}).",
                            )
                        )

            # 7. Save generated alerts into the notifications table
            created = []
            for n_type, priority, message in alerts_to_create:
                cur.execute(
                    """
                    INSERT INTO notifications (user_id, type, priority, message, sent_at)
                    VALUES (%s, %s, %s, %s, %s)
                    RETURNING id, type, priority, message, sent_at
                    """,
                    (user_id, n_type, priority, message, datetime.now(timezone.utc)),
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

    return {"created_count": len(created), "notifications": created}
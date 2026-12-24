"""Evaluate one account at a time using the same snapshot as Home."""

import logging
import os
from datetime import datetime, time, timedelta
from decimal import Decimal
from pathlib import Path
from zoneinfo import ZoneInfo

from auth.database import get_connection
from profiling import router as profile
from profiling.insights import forecast_if_available
from psycopg import Error as DatabaseError
from psycopg.rows import dict_row

MALAYSIA = ZoneInfo("Asia/Kuala_Lumpur")
log = logging.getLogger(__name__)


def in_quiet_hours(now: time, start: time | None, end: time | None) -> bool:
    if start is None or end is None:
        return False
    if start <= end:
        return start <= now <= end
    return now >= start or now <= end


def ringgit(sen: int) -> str:
    return f"RM{Decimal(sen) / 100:.2f}"


def candidates(cur, uid, plan, prefs):
    if not prefs.get("enabled", True):
        return
    today = plan["as_of"]
    limit = plan.get("today_allowance_cents", plan["safe_daily_limit_cents"])
    spent = plan["non_bill_today_cents"]
    if datetime.now(MALAYSIA).strftime("%H:%M") >= prefs.get("summary_time", "09:00"):
        if prefs.get("savings") and plan["forecast_inputs"]["days_remaining"] == 1:
            yield (
                "savings",
                "info",
                "Payday is tomorrow. Review your protected savings.",
            )
        for kind, start, due in [
            ("weekly", today - timedelta(days=7), today.weekday() == 0),
            ("monthly", (today - timedelta(days=1)).replace(day=1), today.day == 1),
        ]:
            if due and prefs.get(kind):
                cur.execute(
                    "SELECT coalesce(sum(amount),0) AS total FROM expense WHERE user_id=%s AND expense_date>=%s AND expense_date<%s",
                    (uid, start, today),
                )
                total = cur.fetchone()["total"]
                yield (
                    kind,
                    "info",
                    f"{kind.title()} spending from {start} to {today - timedelta(days=1)}: RM{total:.2f}",
                )
    if prefs.get("limit", True):
        if plan["shortfall"]:
            yield (
                "limit",
                "urgent",
                "Your balance no longer covers your bills and protected savings.",
            )
        elif spent > 0 and spent >= limit:
            yield (
                "limit",
                "urgent",
                (
                    f"You have spent {ringgit(spent)} today, reaching your "
                    f"{ringgit(limit)} daily limit."
                ),
            )
        elif limit > 0 and spent * 100 >= limit * prefs.get("warning_percent", 80):
            yield (
                "limit",
                "info",
                (
                    f"You have used {ringgit(spent)} of your {ringgit(limit)} daily limit."
                ),
            )

    threshold = prefs.get("low_balance_rm", 0) * 100
    if threshold and plan["spendable_cents"] <= threshold:
        yield (
            "balance",
            "info",
            f"Your spendable balance is at or below {ringgit(threshold)}.",
        )

    if prefs.get("bills", True):
        cur.execute(
            """SELECT b.name, p.amount, p.due_date FROM bill_payment p
               JOIN bill b USING (bill_id)
               WHERE b.user_id=%s AND b.is_active='Y' AND p.status='UNPAID'
                 AND p.due_date BETWEEN %s AND %s::date + %s
               ORDER BY p.due_date, b.bill_id LIMIT 1""",
            (uid, today, today, prefs.get("bill_days", 3)),
        )
        bill = cur.fetchone()
        if bill:
            days = (bill["due_date"] - today).days
            when = (
                "today" if not days else "tomorrow" if days == 1 else f"in {days} days"
            )
            yield (
                "bill",
                "urgent" if days <= 1 else "info",
                (f"{bill['name']} (RM{bill['amount']:.2f}) is due {when}."),
            )

    if prefs.get("forecast", True):
        forecast = (
            plan["forecast"]
            if "forecast" in plan
            else forecast_if_available(plan["forecast_inputs"])
        )
        if forecast and not forecast["will_last"]:
            balance = ringgit(forecast["projected_balance_cents"])
            yield (
                "forecast",
                "urgent" if forecast["projected_balance_cents"] < 0 else "info",
                (
                    f"Your projected payday balance of {balance} falls below protected savings."
                ),
            )

    if prefs.get("anomaly", True):
        cur.execute(
            """SELECT avg(amount) AS average FROM expense
               WHERE user_id=%s AND expense_date < %s AND source IS DISTINCT FROM 'BILL'""",
            (uid, today),
        )
        average = cur.fetchone()["average"]
        if average:
            # Older expense tables do not include a merchant column.
            cur.execute(
                """SELECT amount, to_jsonb(e)->>'merchant' AS merchant FROM expense e
                   WHERE user_id=%s AND cycle_id=%s AND expense_date=%s
                     AND source IS DISTINCT FROM 'BILL' AND amount > %s
                   ORDER BY amount DESC LIMIT 1""",
                (uid, plan["cycle_id"], today, average * Decimal("2.5")),
            )
            expense = cur.fetchone()
            if expense:
                merchant = expense["merchant"] or "a transaction"
                yield (
                    "anomaly",
                    "urgent",
                    (
                        f"RM{expense['amount']:.2f} at {merchant} is unusually high "
                        f"compared with your average of RM{average:.2f}."
                    ),
                )


def generate_alerts(uid: int):
    created = []
    with get_connection() as conn, conn.cursor(row_factory=dict_row) as cur:
        # Serialize manual, app and scheduled checks, including the deduplication read.
        profile.lock_user(cur, uid)
        now = datetime.now(MALAYSIA)
        today = now.date()
        cur.execute(
            """SELECT notif_prefs, quiet_start, quiet_end FROM notification_preferences
               WHERE user_id=%s""",
            (uid,),
        )
        settings = cur.fetchone() or {}
        quiet = in_quiet_hours(
            now.time(), settings.get("quiet_start"), settings.get("quiet_end")
        )
        cur.execute(
            f"""SELECT {profile.FIELDS} FROM pay_cycle WHERE user_id=%s AND is_active='Y'
                AND start_date <= %s AND next_payday > %s""",
            (uid, today, today),
        )
        cycle = cur.fetchone()
        persona = "balanced"
        if cycle:
            plan = profile.dashboard(cur, uid, cycle, today=today)
            persona = plan["spending_type"] or persona
            cur.execute(
                """SELECT type FROM notifications WHERE user_id=%s
                   AND (sent_at AT TIME ZONE 'Asia/Kuala_Lumpur')::date=%s""",
                (uid, today),
            )
            sent = {row["type"] for row in cur.fetchall()}
            for kind, priority, message in candidates(
                cur, uid, plan, settings.get("notif_prefs") or {}
            ):
                if kind in sent or (quiet and priority == "info"):
                    continue
                cur.execute(
                    """INSERT INTO notifications(user_id,type,priority,message,sent_at)
                       VALUES (%s,%s,%s,%s,%s) RETURNING id,type,priority,message,sent_at""",
                    (uid, kind, priority, message, now),
                )
                created.append(cur.fetchone())
    return {
        "in_quiet_hours": quiet,
        "spending_type": persona,
        "created_count": len(created),
        "notifications": created,
    }


def send_push(uid: int, alerts: list):
    """Run after commit. A missing or broken push provider cannot roll back history."""
    path = Path(
        os.environ.get("FIREBASE_KEY_PATH")
        or Path(__file__).resolve().parents[1] / "firebase-key.json"
    )
    if not alerts or not path.is_file():
        return
    try:
        import firebase_admin
        from firebase_admin import credentials, messaging
        from firebase_admin.exceptions import FirebaseError
        from google.auth.exceptions import GoogleAuthError

        try:
            firebase_admin.get_app()
        except ValueError:
            try:
                firebase_admin.initialize_app(credentials.Certificate(str(path)))
            except ValueError:
                # A concurrent worker may have initialized the default app.
                firebase_admin.get_app()
        with get_connection() as conn:
            devices = conn.execute(
                "SELECT fid FROM notification_devices WHERE user_id=%s", (uid,)
            ).fetchall()
            legacy = conn.execute(
                "SELECT fcm_token FROM notification_preferences WHERE user_id=%s AND fcm_token IS NOT NULL",
                (uid,),
            ).fetchall()
        targets = [{"fid": row[0]} for row in devices] + [
            {"token": row[0]} for row in legacy
        ]
        for target in targets:
            try:
                messaging.send(
                    messaging.Message(
                        **target,
                        notification=messaging.Notification(
                            title="DuitSense",
                            body="Open Alerts to review your latest reminders.",
                        ),
                        data={"screen": "alerts", "user_id": str(uid)},
                    )
                )
            except messaging.UnregisteredError:
                with get_connection() as conn:
                    if "fid" in target:
                        conn.execute(
                            "DELETE FROM notification_devices WHERE user_id=%s AND fid=%s",
                            (uid, target["fid"]),
                        )
                    else:
                        conn.execute(
                            "UPDATE notification_preferences SET fcm_token=NULL WHERE user_id=%s AND fcm_token=%s",
                            (uid, target["token"]),
                        )
            except (FirebaseError, GoogleAuthError, ValueError, OSError):
                log.warning("Push delivery failed for one device")
    except (DatabaseError, ImportError, OSError, ValueError, TypeError):
        log.warning("Push provider unavailable. Alerts remain in history.")

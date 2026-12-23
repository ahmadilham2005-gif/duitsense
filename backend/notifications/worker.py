"""Run periodically with python -m notifications.worker. No public scheduler endpoint."""

import logging
from auth.database import get_connection
from notifications.router import check_and_generate_alerts


def run():
    with get_connection() as conn:
        users = conn.execute("""
            SELECT p.user_id FROM notification_preferences p
            JOIN pay_cycle c ON c.user_id=p.user_id AND c.is_active='Y'
            WHERE p.fcm_token IS NOT NULL
            AND (now() AT TIME ZONE 'Asia/Kuala_Lumpur')::date
                BETWEEN c.start_date AND c.next_payday-1
        """).fetchall()
    for (uid,) in users:
        try:
            check_and_generate_alerts(uid)
        except Exception:
            logging.warning("Could not evaluate a scheduled alert")


if __name__ == "__main__":
    run()

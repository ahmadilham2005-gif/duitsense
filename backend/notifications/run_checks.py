"""One pass for a periodic scheduler, including when the app is closed."""

import logging

from auth.database import get_connection

from .service import generate_alerts, send_push


def main():
    with get_connection() as conn:
        accounts = conn.execute(
            "SELECT user_id FROM pay_cycle WHERE is_active='Y'"
        ).fetchall()
    failures = 0
    for (uid,) in accounts:
        try:
            send_push(uid, generate_alerts(uid)["notifications"])
        except Exception:
            failures += 1
            logging.getLogger(__name__).exception("Could not evaluate an active cycle")
    if failures:
        raise SystemExit(f"{failures} alert checks failed")


if __name__ == "__main__":
    main()

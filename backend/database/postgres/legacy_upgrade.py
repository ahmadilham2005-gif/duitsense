"""Render the owner migration for the dual-account Supabase layout only."""

from pathlib import Path

root = Path(__file__).resolve().parent


def render():
    # Only shadow colliding relations in a private schema, never rename legacy data.
    alerts = (root / "002_notifications_forecasts.sql").read_text()
    alerts = alerts[alerts.index("-- Notification history.") :].replace("COMMIT;", "")
    insights = (
        (root / "009_insights.sql")
        .read_text()
        .replace("BEGIN;", "")
        .replace("COMMIT;", "")
    )
    for table in ("forecasts", "savings_goals"):
        insights = insights.replace("public." + table, "duitsense." + table)
    insights = insights.replace("'savings_goals',", "")
    insights = insights.replace(
        "CREATE INDEX IF NOT EXISTS expense_calendar",
        "CREATE INDEX IF NOT EXISTS idx_exp_user_date",
    )
    return (
        """
CREATE SCHEMA IF NOT EXISTS duitsense;
REVOKE ALL ON SCHEMA duitsense FROM PUBLIC,anon,authenticated;
SET LOCAL search_path=duitsense,public;
DO $$
DECLARE t text;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.forecasts'::regclass
 AND confrelid='public.users'::regclass) THEN RAISE EXCEPTION 'Expected dual-account layout'; END IF;
 FOREACH t IN ARRAY ARRAY['app_user','expense','bill','bill_payment','category','pay_cycle']
 LOOP
 EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC,anon,authenticated',t);
 END LOOP;
END $$;
ALTER TABLE public.expense DROP CONSTRAINT IF EXISTS expense_source_check,
 ADD CONSTRAINT expense_source_check CHECK(source IN ('MANUAL','EMAIL','GMAIL','CSV','BILL'));
CREATE UNIQUE INDEX IF NOT EXISTS uq_bill_occurrence ON public.bill_payment(bill_id,due_date);
"""
        + "\n".join(
            (root / file).read_text()
            for file in ("004_import.sql", "005_profile.sql", "006_settings.sql")
        )
        + """
REVOKE ALL ON public.app_session,public.feedback FROM anon,authenticated;
"""
        + (root / "007_remove_authenticator.sql").read_text()
        + (root / "008_income.sql").read_text().replace("BEGIN;", "").replace("COMMIT;", "")
        + alerts
        + insights
        + (root / "011_historical_receipts.sql").read_text().replace("BEGIN;", "").replace("COMMIT;", "")
        + """
ALTER TABLE duitsense.savings_goals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON duitsense.savings_goals FROM PUBLIC,anon,authenticated;
"""
    )


if __name__ == "__main__":
    print(render())

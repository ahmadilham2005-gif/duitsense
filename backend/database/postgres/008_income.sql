BEGIN;
-- An early standalone income branch used a singular table. Preserve its IDs.
DO $$
BEGIN
 IF to_regclass('public.income_entry') IS NOT NULL THEN
   IF to_regclass('public.income_entries') IS NOT NULL THEN
     RAISE EXCEPTION 'Reconcile both income ledgers before continuing';
   END IF;
   ALTER TABLE public.income_entry RENAME TO income_entries;
   ALTER TABLE public.income_entries RENAME COLUMN received_on TO received_date;
   ALTER TABLE public.income_entries RENAME COLUMN payer TO income_type;
   ALTER TABLE public.income_entries ADD COLUMN description text, ADD COLUMN created_at timestamptz DEFAULT now();
   ALTER TABLE public.income_entries ALTER COLUMN source SET DEFAULT 'MANUAL';
 END IF;
END $$;
CREATE UNIQUE INDEX IF NOT EXISTS cycle_owner_key ON public.pay_cycle(user_id,cycle_id);
-- Only additional receipts. The base income is already included in opening_balance.
CREATE TABLE IF NOT EXISTS public.income_entries (
 income_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id bigint NOT NULL, cycle_id bigint NOT NULL,
 FOREIGN KEY(user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id) ON DELETE CASCADE,
 amount numeric(10,2) NOT NULL CHECK(amount>0), income_type text NOT NULL,
 received_date date NOT NULL, description text, source text NOT NULL DEFAULT 'MANUAL',
 created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS income_calendar ON public.income_entries(user_id,cycle_id,received_date);
ALTER TABLE public.income_entries ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.income_entries FROM PUBLIC;
DO $$
DECLARE client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('REVOKE ALL ON public.income_entries FROM %I', client_role);
    END LOOP;
END $$;
ALTER TABLE public.bill ADD COLUMN IF NOT EXISTS category_name varchar(50) NOT NULL DEFAULT 'Bills';
-- Same active cycle, calendar, reservations and whole-sen floors as profiling.insights.
CREATE OR REPLACE VIEW public.v_safe_daily_limit WITH (security_invoker = true) AS
WITH calendar AS (
    SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date AS today
), balances AS (
    SELECT c.user_id, c.cycle_id, today AS calc_date, c.next_payday,
           c.opening_balance + COALESCE((
               SELECT SUM(i.amount) FROM public.income_entries i
               WHERE i.user_id=c.user_id AND i.cycle_id=c.cycle_id
                 AND i.received_date BETWEEN c.start_date AND today
           ), 0) - COALESCE((
               SELECT SUM(e.amount) FROM public.expense e
               WHERE e.user_id=c.user_id AND e.cycle_id=c.cycle_id
                 AND e.expense_date BETWEEN c.start_date AND today
           ), 0) AS current_balance,
           c.protected_savings,
           COALESCE((
               SELECT SUM(p.amount) FROM public.bill_payment p
               JOIN public.bill b USING (bill_id)
               WHERE b.user_id=c.user_id AND b.is_active='Y'
                 AND p.status='UNPAID' AND p.due_date < c.next_payday
           ), 0) AS upcoming_bills,
           c.buffer_pct, c.next_payday - today AS days_left
    FROM public.pay_cycle c CROSS JOIN calendar
    WHERE c.is_active='Y' AND c.start_date <= today AND today < c.next_payday
), plans AS (
    SELECT *, floor(greatest(current_balance - protected_savings - upcoming_bills, 0)
                    * (100 - buffer_pct)) AS spendable_sen
    FROM balances
)
SELECT user_id, cycle_id, calc_date, next_payday, current_balance, protected_savings,
       upcoming_bills, spendable_sen / 100.0 AS spendable, days_left,
       trunc(spendable_sen / days_left, 0) / 100.0 AS safe_daily_limit
FROM plans;
COMMIT;

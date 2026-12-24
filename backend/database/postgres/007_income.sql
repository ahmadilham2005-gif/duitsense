BEGIN;
CREATE TABLE public.income_entry (
    income_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL,
    cycle_id bigint NOT NULL,
    FOREIGN KEY (user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id) ON DELETE CASCADE,
    received_on date NOT NULL,
    payer varchar(60) NOT NULL CHECK (length(trim(payer)) > 0),
    amount numeric(10,2) NOT NULL CHECK (amount > 0),
    source text NOT NULL CHECK (source IN ('GMAIL','MANUAL'))
);
CREATE INDEX income_cycle ON public.income_entry(user_id,cycle_id,received_on);
ALTER TABLE public.income_entry ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.income_entry FROM PUBLIC;
DO $$
DECLARE client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('REVOKE ALL ON public.income_entry FROM %I', client_role);
    END LOOP;
END $$;
ALTER TABLE public.bill ADD COLUMN category_name varchar(50) NOT NULL DEFAULT 'Bills';
-- Same active cycle, calendar, reservations and whole-sen floors as profiling.insights.
CREATE OR REPLACE VIEW public.v_safe_daily_limit WITH (security_invoker = true) AS
WITH calendar AS (
    SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date AS today
), balances AS (
    SELECT c.user_id, c.cycle_id, today AS calc_date, c.next_payday,
           c.opening_balance + COALESCE((
               SELECT SUM(i.amount) FROM public.income_entry i
               WHERE i.user_id=c.user_id AND i.cycle_id=c.cycle_id
                 AND i.received_on BETWEEN c.start_date AND today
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

-- Same active cycle, calendar, reservations and whole-sen floors as profiling.insights.
CREATE OR REPLACE VIEW public.v_safe_daily_limit WITH (security_invoker = true) AS
WITH calendar AS (
    SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date AS today
), balances AS (
    SELECT c.user_id, c.cycle_id, today AS calc_date, c.next_payday,
           c.opening_balance - COALESCE((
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

-- Apply after 006_settings as database owner. Existing amounts are not rewritten.
BEGIN;
ALTER TABLE public.expense
 ADD COLUMN IF NOT EXISTS is_recurring boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS is_exceptional boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS exclude_from_forecast boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS created_at timestamptz,
 ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE public.expense ALTER COLUMN created_at SET DEFAULT now();
CREATE OR REPLACE FUNCTION public.touch_expense() RETURNS trigger LANGUAGE plpgsql
SET search_path = pg_catalog AS $$ BEGIN NEW.updated_at := now(); RETURN NEW; END $$;
CREATE OR REPLACE TRIGGER expense_revision BEFORE INSERT OR UPDATE ON public.expense
 FOR EACH ROW EXECUTE FUNCTION public.touch_expense();
CREATE INDEX IF NOT EXISTS expense_calendar ON public.expense(user_id,expense_date);
CREATE UNIQUE INDEX IF NOT EXISTS cycle_owner_key ON public.pay_cycle(user_id,cycle_id);
ALTER TABLE public.forecasts
 ADD COLUMN IF NOT EXISTS model_version text,
 ADD COLUMN IF NOT EXISTS as_of_date date,
 ADD COLUMN IF NOT EXISTS forecast_end_date date,
 ADD COLUMN IF NOT EXISTS predicted_daily_spend numeric,
 ADD COLUMN IF NOT EXISTS predicted_total_spend numeric,
 ADD COLUMN IF NOT EXISTS projected_surplus numeric,
 ADD COLUMN IF NOT EXISTS risk_level text,
 ADD COLUMN IF NOT EXISTS history_days integer,
 ADD COLUMN IF NOT EXISTS daily_projection jsonb,
 ADD COLUMN IF NOT EXISTS category_projection jsonb,
 ADD COLUMN IF NOT EXISTS prediction_interval jsonb,
 ADD COLUMN IF NOT EXISTS input_revision text;
CREATE UNIQUE INDEX IF NOT EXISTS forecast_snapshot ON public.forecasts(user_id,cycle_id,as_of_date,model_version);
-- Only additional receipts. The base income is already included in opening_balance.
CREATE TABLE IF NOT EXISTS public.income_entries (
 income_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id bigint NOT NULL, cycle_id bigint NOT NULL,
 FOREIGN KEY(user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id) ON DELETE CASCADE,
 amount numeric(10,2) NOT NULL CHECK(amount>0), income_type text NOT NULL,
 received_date date NOT NULL, description text, source text NOT NULL DEFAULT 'MANUAL',
 created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS income_calendar ON public.income_entries(user_id,cycle_id,received_date);
CREATE TABLE IF NOT EXISTS public.savings_goals (
 goal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id bigint NOT NULL REFERENCES public.app_user ON DELETE CASCADE,
 goal_name text NOT NULL,target_amount numeric(10,2) NOT NULL CHECK(target_amount>0),
 target_date date,status text NOT NULL DEFAULT 'active',created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(user_id,goal_id));
CREATE TABLE IF NOT EXISTS public.savings_transactions (
 transaction_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id bigint NOT NULL, cycle_id bigint NOT NULL, goal_id bigint NOT NULL,
 FOREIGN KEY(user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id) ON DELETE CASCADE,
 FOREIGN KEY(user_id,goal_id) REFERENCES public.savings_goals(user_id,goal_id) ON DELETE CASCADE,
 amount numeric(10,2) NOT NULL CHECK(amount>0),
 transaction_type text NOT NULL CHECK(transaction_type IN ('deposit','withdrawal')),
 transaction_date date NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS goal_owner ON public.savings_transactions(user_id,goal_id);
CREATE TABLE IF NOT EXISTS public.user_insights (
 insight_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id bigint NOT NULL,cycle_id bigint NOT NULL,
 FOREIGN KEY(user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id) ON DELETE CASCADE,
 insight_type text NOT NULL,priority integer NOT NULL,payload jsonb NOT NULL,
 deduplication_key text NOT NULL,is_dismissed boolean NOT NULL DEFAULT false,
 expires_at timestamptz,created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(user_id,cycle_id,deduplication_key));
CREATE OR REPLACE VIEW public.v_savings_progress WITH(security_invoker=true) AS
 SELECT g.user_id,g.goal_id,g.goal_name,g.target_amount,g.target_date,
 coalesce(sum(CASE WHEN transaction_type='deposit' THEN amount ELSE -amount END),0) saved
 FROM public.savings_goals g LEFT JOIN public.savings_transactions USING(user_id,goal_id)
 GROUP BY g.goal_id;
CREATE OR REPLACE VIEW public.v_daily_spending WITH(security_invoker=true) AS
 SELECT user_id,cycle_id,expense_date,sum(amount) total,
 coalesce(sum(amount) FILTER(WHERE source IS DISTINCT FROM 'BILL' AND NOT is_exceptional AND NOT exclude_from_forecast),0) routine
 FROM public.expense GROUP BY 1,2,3;
CREATE OR REPLACE VIEW public.v_category_trends WITH(security_invoker=true) AS
 SELECT user_id,category_id,date_trunc('month',expense_date)::date month_start,sum(amount) total
 FROM public.expense GROUP BY 1,2,3;
CREATE OR REPLACE VIEW public.v_spending_patterns WITH(security_invoker=true) AS
 SELECT user_id,extract(isodow FROM expense_date) weekday,sum(routine) total,count(*) recorded_days
 FROM public.v_daily_spending GROUP BY 1,2;
CREATE OR REPLACE VIEW public.v_cycle_summary WITH(security_invoker=true) AS
 SELECT c.user_id,c.cycle_id,start_date,next_payday,protected_savings,
 income_amount+coalesce((SELECT sum(amount) FROM public.income_entries i WHERE i.user_id=c.user_id AND i.cycle_id=c.cycle_id),0) income,
 coalesce((SELECT sum(amount) FROM public.expense e WHERE e.user_id=c.user_id AND e.cycle_id=c.cycle_id),0) expenses
 FROM public.pay_cycle c;
CREATE OR REPLACE VIEW public.v_monthly_cashflow WITH(security_invoker=true) AS
 SELECT user_id,date_trunc('month',day)::date month_start,sum(income) income,sum(expenses) expenses
 FROM (SELECT user_id,start_date AS day,income_amount income,0 expenses FROM public.pay_cycle
 UNION ALL SELECT user_id,received_date,amount,0 FROM public.income_entries
 UNION ALL SELECT user_id,expense_date,0,amount FROM public.expense) x GROUP BY 1,2;
DO $$
DECLARE obj text; role_name text;
BEGIN
 FOREACH obj IN ARRAY ARRAY['income_entries','savings_goals','savings_transactions','user_insights',
 'v_monthly_cashflow','v_cycle_summary','v_spending_patterns','v_daily_spending','v_category_trends','v_savings_progress']
 LOOP
 IF left(obj,2)<>'v_' THEN EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',obj); END IF;
 EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC',obj);
 FOR role_name IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
 EXECUTE format('REVOKE ALL ON public.%I FROM %I',obj,role_name);
 END LOOP;
 END LOOP;
END $$;
CREATE OR REPLACE VIEW public.v_safe_daily_limit WITH (security_invoker = true) AS
WITH calendar AS (
    SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Asia/Kuala_Lumpur')::date AS today
), balances AS (
    SELECT c.user_id, c.cycle_id, today AS calc_date, c.next_payday,
           c.opening_balance + COALESCE((SELECT sum(amount) FROM public.income_entries i WHERE i.user_id=c.user_id AND i.cycle_id=c.cycle_id AND i.received_date<=today),0) - COALESCE((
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

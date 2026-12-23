-- Fresh PostgreSQL 15+ database only. Fail closed on any existing core table.
BEGIN;
CREATE TABLE public.app_user (
    user_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email text UNIQUE NOT NULL,
    display_name text NOT NULL,
    password_hash text NOT NULL
);
CREATE TABLE public.pay_cycle (
    cycle_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES public.app_user,
    income_amount numeric(10,2) NOT NULL CHECK (income_amount >= 0),
    opening_balance numeric(10,2) NOT NULL CHECK (opening_balance >= 0),
    protected_savings numeric(10,2) NOT NULL CHECK (protected_savings BETWEEN 0 AND opening_balance),
    buffer_pct integer DEFAULT 5 NOT NULL CHECK (buffer_pct BETWEEN 0 AND 50),
    start_date date NOT NULL,
    next_payday date NOT NULL CHECK (next_payday > start_date),
    is_active char(1) NOT NULL CHECK (is_active IN ('Y','N')),
    UNIQUE (user_id,cycle_id)
);
CREATE UNIQUE INDEX uq_one_active_cycle ON public.pay_cycle(user_id) WHERE is_active='Y';
CREATE TABLE public.category (
    category_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint REFERENCES public.app_user,
    name text NOT NULL
);
CREATE TABLE public.expense (
    expense_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES public.app_user,
    cycle_id bigint NOT NULL,
    FOREIGN KEY (user_id,cycle_id) REFERENCES public.pay_cycle(user_id,cycle_id),
    category_id bigint REFERENCES public.category,
    expense_date date NOT NULL,
    amount numeric(10,2) NOT NULL CHECK (amount > 0),
    source text NOT NULL DEFAULT 'MANUAL',
    merchant text
);
CREATE INDEX ix_expense_history ON public.expense(user_id,cycle_id,expense_date);
CREATE TABLE public.bill (
    bill_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES public.app_user,
    name text NOT NULL,
    is_active char(1) NOT NULL CHECK (is_active IN ('Y','N')),
    amount numeric(10,2) NOT NULL CHECK (amount > 0),
    frequency text NOT NULL CHECK (frequency IN ('ONCE','WEEKLY','MONTHLY','YEARLY')),
    next_due_date date NOT NULL
);
CREATE TABLE public.bill_payment (
    bill_id bigint NOT NULL REFERENCES public.bill,
    due_date date NOT NULL,
    amount numeric(10,2) NOT NULL CHECK (amount > 0),
    status text NOT NULL CHECK (status IN ('PAID','UNPAID')),
    paid_on date,
    PRIMARY KEY (bill_id,due_date)
);
ALTER TABLE public.app_user ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pay_cycle ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expense ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.category ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bill ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bill_payment ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_user, public.pay_cycle, public.category, public.expense, public.bill, public.bill_payment FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('REVOKE ALL ON public.app_user, public.pay_cycle, public.category, public.expense, public.bill, public.bill_payment FROM %I', client_role);
    END LOOP;
END $$;
COMMIT;

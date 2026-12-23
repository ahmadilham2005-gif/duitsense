-- Optional private research database only. Matches tools/load_receipts.py.
BEGIN;
CREATE TABLE IF NOT EXISTS public.receipt_samples (
    file_name text PRIMARY KEY,
    source_type text,
    merchant text,
    amount numeric(10,2) NOT NULL CHECK (amount > 0),
    txn_date date NOT NULL,
    redacted_text text NOT NULL,
    label_category text,
    direction text NOT NULL CHECK (direction IN ('expense','income'))
);
ALTER TABLE public.receipt_samples ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.receipt_samples FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('REVOKE ALL ON public.receipt_samples FROM %I', client_role);
    END LOOP;
END $$;
COMMIT;

-- Private legacy research loader. Never used by the expense API.
CREATE TABLE IF NOT EXISTS public.receipt_samples (
    file_name text PRIMARY KEY,
    source_type text, merchant text, amount numeric(12,2) NOT NULL CHECK(amount > 0),
    txn_date date NOT NULL, redacted_text text NOT NULL, label_category text,
    direction text NOT NULL CHECK(direction IN ('income','expense'))
);
ALTER TABLE public.receipt_samples ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.receipt_samples FROM PUBLIC, anon, authenticated;

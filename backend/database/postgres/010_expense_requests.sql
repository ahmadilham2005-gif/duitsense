-- Optional client retry key for financial writes. No receipt data is stored.
BEGIN;
ALTER TABLE public.expense ADD COLUMN IF NOT EXISTS request_id varchar(32);
CREATE UNIQUE INDEX IF NOT EXISTS expense_request_per_user
    ON public.expense(user_id,request_id) WHERE request_id IS NOT NULL;
COMMIT;

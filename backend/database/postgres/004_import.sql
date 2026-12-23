CREATE TABLE IF NOT EXISTS public.receipt_imports (
    user_id bigint NOT NULL REFERENCES public.app_user(user_id) ON DELETE CASCADE,
    fingerprint text NOT NULL,
    PRIMARY KEY(user_id, fingerprint)
);
ALTER TABLE public.receipt_imports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.receipt_imports FROM PUBLIC, anon, authenticated;

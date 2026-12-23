ALTER TABLE public.app_user
    ADD COLUMN IF NOT EXISTS phone text,
    ADD COLUMN IF NOT EXISTS occupation text;

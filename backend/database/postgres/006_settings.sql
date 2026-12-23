ALTER TABLE public.app_user
 ADD COLUMN IF NOT EXISTS avatar text,
 ADD COLUMN IF NOT EXISTS otp_secret text,
 ADD COLUMN IF NOT EXISTS otp_pending text,
 ADD COLUMN IF NOT EXISTS otp_step bigint DEFAULT 0 NOT NULL,
 ADD COLUMN IF NOT EXISTS otp_attempts integer DEFAULT 0 NOT NULL,
 ADD COLUMN IF NOT EXISTS otp_window timestamptz;
ALTER TABLE public.category
 ADD COLUMN IF NOT EXISTS archived boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS icon integer NOT NULL DEFAULT 0,
 ADD COLUMN IF NOT EXISTS colour integer NOT NULL DEFAULT 0;
ALTER TABLE public.expense ADD COLUMN IF NOT EXISTS payment_method text, ADD COLUMN IF NOT EXISTS merchant text;
CREATE TABLE IF NOT EXISTS public.app_session (
 id uuid PRIMARY KEY, user_id bigint NOT NULL REFERENCES public.app_user ON DELETE CASCADE,
 created_at timestamptz NOT NULL DEFAULT now(), expires_at timestamptz NOT NULL
);
CREATE INDEX IF NOT EXISTS session_owner ON public.app_session(user_id);
ALTER TABLE public.app_session ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_session FROM PUBLIC;
CREATE TABLE IF NOT EXISTS public.feedback (
 user_id bigint NOT NULL REFERENCES public.app_user ON DELETE CASCADE,
 created_at timestamptz NOT NULL DEFAULT now(), message text NOT NULL
);
ALTER TABLE public.feedback ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.feedback FROM PUBLIC;

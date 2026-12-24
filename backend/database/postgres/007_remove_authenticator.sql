-- Stop older API processes before upgrading. This single statement is atomic.
DO $migration$
BEGIN
  PERFORM set_config('lock_timeout', '3s', true);
  LOCK TABLE public.app_user IN ACCESS EXCLUSIVE MODE;
  IF EXISTS (
    SELECT FROM public.app_user AS u
    WHERE to_jsonb(u)->>'otp_secret' IS NOT NULL
       OR to_jsonb(u)->>'otp_pending' IS NOT NULL
       OR to_jsonb(u)->>'otp_window' IS NOT NULL
       OR COALESCE(to_jsonb(u)->>'otp_attempts', '0') <> '0'
       OR COALESCE(to_jsonb(u)->>'otp_step', '0') <> '0'
  ) THEN
    RAISE EXCEPTION 'Authenticator data exists. Stop and review before upgrading.';
  END IF;
  ALTER TABLE public.app_user
    DROP COLUMN IF EXISTS otp_secret,
    DROP COLUMN IF EXISTS otp_pending,
    DROP COLUMN IF EXISTS otp_step,
    DROP COLUMN IF EXISTS otp_attempts,
    DROP COLUMN IF EXISTS otp_window;
END
$migration$;

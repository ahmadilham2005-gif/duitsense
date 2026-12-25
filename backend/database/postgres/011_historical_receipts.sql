-- An imported payment can predate every known pay cycle.
BEGIN;
ALTER TABLE public.expense ALTER COLUMN cycle_id DROP NOT NULL;
ALTER TABLE public.income_entries ALTER COLUMN cycle_id DROP NOT NULL;
ALTER TABLE public.expense ADD CONSTRAINT expense_cycle_or_import
    CHECK (cycle_id IS NOT NULL OR source IS NOT DISTINCT FROM 'GMAIL');
ALTER TABLE public.income_entries ADD CONSTRAINT income_cycle_or_import
    CHECK (cycle_id IS NOT NULL OR source IS NOT DISTINCT FROM 'GMAIL');
-- The composite owner FK cannot check a missing cycle.
ALTER TABLE public.income_entries ADD CONSTRAINT income_owner
    FOREIGN KEY (user_id) REFERENCES public.app_user(user_id) ON DELETE CASCADE;
COMMIT;

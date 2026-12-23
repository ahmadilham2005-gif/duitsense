-- Server-only cache for the app_user family of accounts.
-- Run once as the backend table owner. No Supabase Auth user maps to these IDs.
begin;
create table public.user_profile (
    user_id bigint primary key references public.app_user(user_id) on delete cascade,
    cycle_id bigint not null references public.pay_cycle(cycle_id) on delete cascade,
    cluster_id integer not null check (cluster_id between 0 and 2),
    spending_type text not null check (spending_type in ('saver','balanced','impulsive')),
    features jsonb not null,
    computed_at timestamptz not null default now()
);
alter table public.user_profile enable row level security;
revoke all on public.user_profile FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('revoke all on public.user_profile FROM %I', client_role);
    END LOOP;
END $$;
commit;

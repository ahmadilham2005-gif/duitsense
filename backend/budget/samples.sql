-- Separate research staging area. No link to production users or expenses.
begin;
create schema if not exists budget_research;
revoke all on schema budget_research FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('revoke all on schema budget_research FROM %I', client_role);
    END LOOP;
END $$;
create table if not exists budget_research.receipt_samples(
    filename text primary key, source_type text not null, merchant text not null,
    receipt_date date not null, amount numeric(10,2) not null check(amount>0),
    category text not null, direction text not null check(direction in ('expense','income')),
    redacted_text text not null
);
alter table budget_research.receipt_samples enable row level security;
revoke all on budget_research.receipt_samples FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('revoke all on budget_research.receipt_samples FROM %I', client_role);
    END LOOP;
END $$;
commit;

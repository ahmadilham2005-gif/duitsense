-- Supabase PostgreSQL. Apply as owner after confirming the app_user schema.
-- Only the trusted backend role should read or write these records.
begin;
alter table public.expense add column if not exists source text default 'MANUAL';
alter table public.bill add column if not exists amount numeric(10,2) check(amount>0);
alter table public.bill add column if not exists next_due_date date;
alter table public.bill add column if not exists frequency text
    check(frequency in ('ONCE','WEEKLY','MONTHLY','YEARLY'));
alter table public.bill_payment add column if not exists paid_on date;
-- Do not silently discard duplicate payments. Stop and reconcile first.
do $$
begin
  if not exists (select 1 from pg_index where indrelid='public.bill_payment'::regclass
      and indisunique and indpred is null and indisvalid
      and pg_get_indexdef(indexrelid) like '%(bill_id, due_date)') then
    create unique index budget_occurrence on public.bill_payment(bill_id,due_date);
  end if;
end $$;
alter table public.expense enable row level security;
alter table public.bill enable row level security;
alter table public.bill_payment enable row level security;
alter table public.category enable row level security;
revoke all on public.expense, public.bill, public.bill_payment, public.category FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('revoke all on public.expense, public.bill, public.bill_payment, public.category FROM %I', client_role);
    END LOOP;
END $$;
insert into public.category(user_id,name)
select null,'Transfers' where not exists(
    select 1 from public.category where user_id is null and lower(name)='transfers');
commit;

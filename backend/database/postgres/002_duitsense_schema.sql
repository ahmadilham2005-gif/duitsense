-- DuitSense | Spending Limit & Budget Module | PostgreSQL / Supabase migration
-- Converted from backend/database/duitsense_schema.sql (Oracle 19c+ original kept intact).

begin;

-- 1. USERS -------------------------------------------------------------
create table if not exists app_user (
    user_id        bigint generated always as identity primary key,
    email          varchar(255) not null unique,
    password_hash  varchar(255) not null,
    display_name   varchar(100),
    created_at     timestamptz not null default now()
);

-- 2. PAYDAY CYCLE / INCOME ---------------------------------------------
-- One row per allowance period. Latest active row drives the daily limit.
create table if not exists pay_cycle (
    cycle_id          bigint generated always as identity primary key,
    user_id           bigint not null references app_user(user_id) on delete cascade,
    income_amount     numeric(10,2) not null check (income_amount >= 0),
    start_date        date not null,
    next_payday       date not null,
    opening_balance   numeric(10,2) not null,          -- balance at start_date (incl. income)
    protected_savings numeric(10,2) not null default 0 check (protected_savings >= 0),
    buffer_pct        numeric(5,2) not null default 10 check (buffer_pct between 0 and 50),
    is_active         char(1) not null default 'Y' check (is_active in ('Y','N')),
    constraint chk_cycle_dates check (next_payday > start_date)
);
create index if not exists idx_cycle_user on pay_cycle(user_id, is_active);
-- Only ONE active cycle per user (v_safe_daily_limit assumes this)
create unique index if not exists uq_one_active_cycle
    on pay_cycle (user_id)
    where is_active = 'Y';

-- 3. CATEGORY ----------------------------------------------------------
create table if not exists category (
    category_id  bigint generated always as identity primary key,
    user_id      bigint references app_user(user_id) on delete cascade, -- NULL = system default
    name         varchar(50) not null,
    constraint uq_category unique (user_id, name)
);
-- Standard SQL UNIQUE allows multiple NULL user_id rows; guard system defaults explicitly
create unique index if not exists uq_category_system_name
    on category (lower(name))
    where user_id is null;

-- 4. EXPENSE -----------------------------------------------------------
create table if not exists expense (
    expense_id    bigint generated always as identity primary key,
    user_id       bigint not null references app_user(user_id) on delete cascade,
    cycle_id      bigint references pay_cycle(cycle_id),
    category_id   bigint references category(category_id),
    amount        numeric(10,2) not null check (amount > 0),
    merchant      varchar(150),
    description   varchar(255),
    expense_date  date not null default current_date,
    source        varchar(10) not null default 'MANUAL'
                  check (source in ('MANUAL','EMAIL','BILL')),
    receipt_id    bigint,                       -- FK added after receipt table
    is_anomaly    char(1) not null default 'N' check (is_anomaly in ('Y','N')),
    created_at    timestamptz not null default now()
);
create index if not exists idx_exp_user_date on expense(user_id, expense_date);

-- 5. BILL / SUBSCRIPTION ----------------------------------------------
create table if not exists bill (
    bill_id       bigint generated always as identity primary key,
    user_id       bigint not null references app_user(user_id) on delete cascade,
    category_id   bigint references category(category_id),
    name          varchar(100) not null,           -- e.g. Spotify, Rent, Postpaid
    amount        numeric(10,2) not null check (amount > 0),
    bill_type     varchar(15) not null default 'BILL'
                  check (bill_type in ('BILL','SUBSCRIPTION','ONE_OFF')),
    frequency     varchar(10) not null default 'MONTHLY'
                  check (frequency in ('ONCE','WEEKLY','MONTHLY','YEARLY')),
    next_due_date date not null,
    is_active     char(1) not null default 'Y' check (is_active in ('Y','N'))
);
create index if not exists idx_bill_user_due on bill(user_id, next_due_date);

-- Tracks each bill occurrence: upcoming vs paid (so paid bills stop reducing spendable)
create table if not exists bill_payment (
    payment_id   bigint generated always as identity primary key,
    bill_id      bigint not null references bill(bill_id) on delete cascade,
    due_date     date not null,
    amount       numeric(10,2) not null,
    status       varchar(10) not null default 'UNPAID' check (status in ('UNPAID','PAID')),
    paid_on      date,
    constraint uq_bill_occurrence unique (bill_id, due_date)
);

-- 6. RECEIPT (sanitised email receipts only, NO personal data) ---------
create table if not exists receipt (
    receipt_id     bigint generated always as identity primary key,
    user_id        bigint not null references app_user(user_id) on delete cascade,
    gmail_msg_id   varchar(64) not null,           -- dedupe
    sender_domain  varchar(100),                   -- e.g. maybank2u.com.my
    merchant       varchar(150),
    amount         numeric(10,2),
    receipt_date   date,
    sanitized_text text,                           -- redacted body
    parsed_status  varchar(10) not null default 'PENDING'
                   check (parsed_status in ('PENDING','PARSED','FAILED')),
    constraint uq_receipt_msg unique (user_id, gmail_msg_id)
);

do $$
begin
    if not exists (
        select 1 from pg_constraint where conname = 'fk_exp_receipt'
    ) then
        alter table expense add constraint fk_exp_receipt
            foreign key (receipt_id) references receipt(receipt_id);
    end if;
end $$;

-- 7. DAILY LIMIT LOG (feeds forecasting + notification modules) --------
create table if not exists daily_limit_log (
    log_id           bigint generated always as identity primary key,
    user_id          bigint not null references app_user(user_id) on delete cascade,
    log_date         date not null,
    current_balance  numeric(10,2),
    spendable        numeric(10,2),
    days_left        smallint,
    safe_daily_limit numeric(10,2),
    spent_today      numeric(10,2),
    constraint uq_limit_day unique (user_id, log_date)
);

-- 8. DEFAULT CATEGORIES (safe to re-run: no duplicates) ----------------
insert into category (user_id, name)
values
    (null, 'Food'),
    (null, 'Transport'),
    (null, 'Bills'),
    (null, 'Subscriptions'),
    (null, 'Shopping'),
    (null, 'Education'),
    (null, 'Entertainment'),
    (null, 'Others')
on conflict (lower(name)) where user_id is null do nothing;

-- =====================================================================
-- SAFE DAILY LIMIT
--   current_balance = opening_balance - sum(expenses in cycle)
--   upcoming_bills  = sum(UNPAID bill_payment due between today and day before payday)
--   spendable       = (current_balance - protected_savings - upcoming_bills) * (1 - buffer_pct/100)
--   days_left       = next_payday - current_date        (min 1)
--   safe_daily_limit= greatest(spendable, 0) / days_left
-- =====================================================================
create or replace view v_safe_daily_limit as
select
    c.user_id,
    c.cycle_id,
    current_date                                          as calc_date,
    c.next_payday,
    c.opening_balance - coalesce(e.total_spent, 0)        as current_balance,
    c.protected_savings,
    coalesce(b.upcoming_bills, 0)                         as upcoming_bills,
    greatest(
        (c.opening_balance - coalesce(e.total_spent, 0)
         - c.protected_savings - coalesce(b.upcoming_bills, 0))
        * (1 - c.buffer_pct / 100.0), 0)                  as spendable,
    greatest((c.next_payday - current_date), 1)           as days_left,
    round(
        greatest(
            (c.opening_balance - coalesce(e.total_spent, 0)
             - c.protected_savings - coalesce(b.upcoming_bills, 0))
            * (1 - c.buffer_pct / 100.0), 0)
        / greatest((c.next_payday - current_date), 1), 2) as safe_daily_limit
from pay_cycle c
left join (
    select cycle_id, sum(amount) as total_spent
    from expense
    group by cycle_id
) e on e.cycle_id = c.cycle_id
left join (
    select bl.user_id, sum(bp.amount) as upcoming_bills
    from bill_payment bp
    join bill bl on bl.bill_id = bp.bill_id
    join pay_cycle pc on pc.user_id = bl.user_id and pc.is_active = 'Y'
    where bp.status = 'UNPAID'
      and bp.due_date >= current_date
      and bp.due_date <  pc.next_payday
    group by bl.user_id
) b on b.user_id = c.user_id
where c.is_active = 'Y';

commit;

-- Minimal, isolated fixture for the columns used by the app_user API.
create table app_user (
    user_id bigint generated always as identity primary key, email text unique not null,
    display_name text not null, password_hash text not null
);
create table pay_cycle (
    cycle_id bigint generated always as identity primary key,
    user_id bigint references app_user, income_amount numeric not null,
    opening_balance numeric not null, protected_savings numeric not null,
    buffer_pct numeric not null, start_date date not null, next_payday date not null,
    is_active char(1) not null check (is_active in ('Y','N'))
);
create unique index uq_one_active_cycle on pay_cycle(user_id) where is_active='Y';
create table category (category_id bigint primary key, user_id bigint, name text);
create table expense (
    user_id bigint, cycle_id bigint, category_id bigint, expense_date date, amount numeric
);
create table bill (bill_id bigint primary key, user_id bigint, name text, is_active char(1));
create table bill_payment (bill_id bigint, due_date date, amount numeric, status text);

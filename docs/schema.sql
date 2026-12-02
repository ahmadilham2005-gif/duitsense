-- User profile (one row per logged-in user; id comes from Supabase Auth)
create table profiles (
  id uuid primary key references auth.users(id),
  full_name text,
  allowance_amount numeric(10,2) not null default 0,
  pay_cycle text not null default 'monthly',      -- monthly / weekly
  next_payday date,
  current_balance numeric(10,2) not null default 0,
  protected_savings numeric(10,2) not null default 0,
  spending_type text,                              -- saver / balanced / impulsive (from K-Means)
  fcm_token text,                                  -- device token for push
  notif_prefs jsonb not null default '{"limit":true,"bills":true,"forecast":true,"anomaly":true}',
  quiet_start time, quiet_end time,
  created_at timestamptz default now()
);

-- Every expense (manual or captured from email receipt)
create table expenses (
  id bigint generated always as identity primary key,
  user_id uuid not null references profiles(id),
  spent_at timestamptz not null,
  amount numeric(10,2) not null check (amount > 0),
  merchant text,
  category text,                                   -- Food, Transport, Bills, etc.
  source text not null default 'manual',           -- manual / email
  source_ref text,                                 -- email message id (to avoid duplicates)
  created_at timestamptz default now(),
  unique (user_id, source_ref)
);

-- Bills and subscriptions
create table bills (
  id bigint generated always as identity primary key,
  user_id uuid not null references profiles(id),
  name text not null,
  amount numeric(10,2) not null,
  due_date date not null,
  repeat_monthly boolean not null default true,
  is_paid boolean not null default false
);

-- Saved forecast results (so the app and notifications can read them)
create table forecasts (
  id bigint generated always as identity primary key,
  user_id uuid not null references profiles(id),
  created_at timestamptz default now(),
  will_last boolean,
  projected_balance numeric(10,2),
  confidence numeric(4,2),
  scenarios jsonb                                  -- careful / normal / excessive results
);

-- Notification history
create table notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references profiles(id),
  type text not null,                              -- limit / bill / forecast / anomaly
  priority text not null default 'info',           -- urgent / info
  message text not null,
  sent_at timestamptz default now()
);

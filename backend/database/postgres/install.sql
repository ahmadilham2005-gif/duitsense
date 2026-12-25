-- Run with psql in a new empty database as its owner.
\set ON_ERROR_STOP on
\ir 000_core.sql
\ir ../../profiling/user_profile.sql
\ir ../../budget/setup.sql
\ir 001_safe_daily_limit_view.sql
\ir 002_notifications_forecasts.sql
\ir 004_import.sql
\ir 005_profile.sql
\ir 006_settings.sql
\ir 007_remove_authenticator.sql
\ir 008_income.sql
\ir 009_insights.sql
\ir 010_expense_requests.sql
\ir 011_historical_receipts.sql

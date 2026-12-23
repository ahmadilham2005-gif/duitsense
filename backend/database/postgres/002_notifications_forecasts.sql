-- =====================================================================
-- 002: make notifications / forecasts match backend/notifications/router.py
--      and point them at app_user (the table the rest of the app uses).
--
-- SAFE-GUARDED: aborts if any of the old tables already contains rows.
-- BACK UP THE DATABASE BEFORE RUNNING. Test on a copy first.
--
-- Replaces (all empty at time of writing):
--   notifications, forecasts, device_tokens, notification_preferences
-- Does NOT touch: app_user, pay_cycle, bill, bill_payment, expense,
--   category, receipt, user_profile, receipt_samples, profiles, ...
-- =====================================================================

BEGIN;

-- A fresh install has no legacy tables. Refuse to replace populated tables.
DO $$
DECLARE
    item text;
    populated boolean;
BEGIN
    FOREACH item IN ARRAY ARRAY['notifications','forecasts','device_tokens','notification_preferences']
    LOOP
        IF to_regclass('public.' || item) IS NOT NULL THEN
            EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I)', item) INTO populated;
            IF populated THEN
                RAISE EXCEPTION 'Refusing to replace populated table %', item;
            END IF;
        END IF;
    END LOOP;
END $$;

DROP TABLE IF EXISTS public.notifications, public.forecasts, public.device_tokens, public.notification_preferences;

-- Notification history. Columns match the router's INSERT:
--   (user_id, type, priority, message, sent_at)
CREATE TABLE notifications (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    type        TEXT   NOT NULL,                       -- limit / bill / forecast / anomaly
    priority    TEXT   NOT NULL DEFAULT 'info' CHECK (priority IN ('urgent','info')),
    message     TEXT   NOT NULL,
    sent_at     TIMESTAMPTZ DEFAULT now(),
    read_at     TIMESTAMPTZ
);
CREATE INDEX ix_notifications_user ON notifications (user_id, sent_at DESC);

-- One row per user: replaces the notification fields the router used to
-- read/write on "profiles" (fcm_token, notif_prefs, quiet hours).
CREATE TABLE notification_preferences (
    user_id      BIGINT PRIMARY KEY REFERENCES app_user(user_id) ON DELETE CASCADE,
    fcm_token    TEXT,
    notif_prefs  JSONB NOT NULL DEFAULT '{"limit":true,"bills":true,"forecast":true,"anomaly":true}',
    quiet_start  TIME,
    quiet_end    TIME,
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Saved forecast results. Router reads: will_last, projected_balance.
CREATE TABLE forecasts (
    id                 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id            BIGINT NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    cycle_id           BIGINT REFERENCES pay_cycle(cycle_id) ON DELETE SET NULL,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    will_last          BOOLEAN,
    projected_balance  NUMERIC(10,2),
    confidence         NUMERIC(4,2),
    scenarios          JSONB          -- careful / normal / excessive results
);
CREATE INDEX ix_forecasts_user ON forecasts (user_id, created_at DESC);

-- Same protection as the budget tables: backend connects directly,
-- the public API gets nothing.
ALTER TABLE notifications            ENABLE ROW LEVEL SECURITY;
ALTER TABLE notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE forecasts                ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON notifications, notification_preferences, forecasts FROM anon, authenticated;

COMMIT;

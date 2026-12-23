-- Fresh installation or upgrade from the numeric app_user notification schema.
-- Reject incompatible legacy layouts without dropping any tables or data.
BEGIN;
DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['notifications','notification_preferences','forecasts'] LOOP
        IF to_regclass('public.' || t) IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM information_schema.columns
            WHERE table_schema='public' AND table_name=t
              AND column_name='user_id' AND data_type IN ('bigint','integer')
        ) THEN
            RAISE EXCEPTION 'Incompatible %. Migrate the legacy account mapping separately.', t;
        END IF;
    END LOOP;
END $$;
SET LOCAL search_path TO public;

-- Notification history. Columns match the router's INSERT:
--   (user_id, type, priority, message, sent_at)
CREATE TABLE IF NOT EXISTS notifications (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    type        TEXT   NOT NULL,                       -- limit / bill / forecast / anomaly
    priority    TEXT   NOT NULL DEFAULT 'info' CHECK (priority IN ('urgent','info')),
    message     TEXT   NOT NULL,
    sent_at     TIMESTAMPTZ DEFAULT now(),
    read_at     TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS ix_notifications_user ON notifications (user_id, sent_at DESC);

-- One row per user: replaces the notification fields the router used to
-- read/write on "profiles" (fcm_token, notif_prefs, quiet hours).
CREATE TABLE IF NOT EXISTS notification_preferences (
    user_id      BIGINT PRIMARY KEY REFERENCES app_user(user_id) ON DELETE CASCADE,
    fcm_token    TEXT,
    notif_prefs  JSONB NOT NULL DEFAULT '{"limit":true,"bills":true,"forecast":true,"anomaly":true}',
    quiet_start  TIME,
    quiet_end    TIME,
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Retain historical forecasts. Alerts calculate from the current cycle.
CREATE TABLE IF NOT EXISTS forecasts (
    id                 BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id            BIGINT NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    cycle_id           BIGINT REFERENCES pay_cycle(cycle_id) ON DELETE SET NULL,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    will_last          BOOLEAN,
    projected_balance  NUMERIC(10,2),
    confidence         NUMERIC(4,2),
    scenarios          JSONB          -- careful / normal / excessive results
);
CREATE INDEX IF NOT EXISTS ix_forecasts_user ON forecasts (user_id, created_at DESC);

-- Each installation has one current account. Leave existing token rows intact.
CREATE TABLE IF NOT EXISTS notification_devices (
    fid text PRIMARY KEY,
    user_id bigint NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_notification_devices_user ON notification_devices(user_id);
ALTER TABLE notification_devices ENABLE ROW LEVEL SECURITY;

-- Same protection as the budget tables: backend connects directly,
-- the public API gets nothing.
ALTER TABLE notifications            ENABLE ROW LEVEL SECURITY;
ALTER TABLE notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE forecasts                ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON notifications, notification_preferences, forecasts, notification_devices FROM PUBLIC;
DO $$
DECLARE
    client_role text;
BEGIN
    FOR client_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon','authenticated') LOOP
        EXECUTE format('REVOKE ALL ON notifications, notification_preferences, forecasts, notification_devices FROM %I', client_role);
    END LOOP;
END $$;

COMMIT;

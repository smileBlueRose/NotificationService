-- v1: v0 + daily partitions for notifications and accepted_events (SIS #1: 30-day TTL via dropping the oldest day).
-- A partitioned table's primary key must include the partition key, so PKs become (id, timestamp).
CREATE TABLE IF NOT EXISTS accepted_events (
    event_id UUID NOT NULL,
    accepted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, accepted_at)
) PARTITION BY RANGE (accepted_at);

CREATE TABLE IF NOT EXISTS recipients (
    recipient_id BIGINT PRIMARY KEY,
    email TEXT,
    email_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    push_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    locale TEXT NOT NULL DEFAULT 'en'
);

CREATE TABLE IF NOT EXISTS recipient_devices (
    device_token TEXT PRIMARY KEY,
    recipient_id BIGINT NOT NULL REFERENCES recipients (recipient_id) ON DELETE CASCADE,
    platform TEXT NOT NULL CHECK (platform IN ('ios', 'android'))
);

CREATE INDEX IF NOT EXISTS recipient_devices_recipient_id_idx ON recipient_devices (recipient_id);

CREATE TABLE IF NOT EXISTS notifications (
    notification_id UUID NOT NULL,
    event_id UUID NOT NULL,
    channel TEXT NOT NULL CHECK (channel IN ('email', 'push')),
    target TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('PENDING', 'RETRYING', 'SENT', 'FAILED')),
    attempts INT NOT NULL DEFAULT 0,
    last_error TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    sent_at TIMESTAMPTZ,
    PRIMARY KEY (notification_id, created_at)
) PARTITION BY RANGE (created_at);

-- One partition per day: the 30 days of seeded data (31 calendar days) plus today and tomorrow.
DO $$
DECLARE
    day DATE;
BEGIN
    FOR day IN SELECT generate_series(current_date - 31, current_date + 1, interval '1 day')::date LOOP
        EXECUTE format(
            'CREATE TABLE IF NOT EXISTS %I PARTITION OF notifications FOR VALUES FROM (%L) TO (%L)',
            'notifications_' || to_char(day, 'YYYYMMDD'), day, day + 1
        );
        EXECUTE format(
            'CREATE TABLE IF NOT EXISTS %I PARTITION OF accepted_events FOR VALUES FROM (%L) TO (%L)',
            'accepted_events_' || to_char(day, 'YYYYMMDD'), day, day + 1
        );
    END LOOP;
END
$$;

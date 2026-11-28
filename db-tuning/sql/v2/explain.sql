-- EXPLAIN (ANALYZE, BUFFERS) of every SIS #2 query with real values from the seeded data.
-- Each statement runs once before EXPLAIN so the plan is shown warm; writes are rolled back.
\set ON_ERROR_STOP on
\pset pager off

SELECT event_id FROM accepted_events ORDER BY accepted_at DESC LIMIT 1 \gset
SELECT notification_id FROM notifications WHERE status = 'PENDING' LIMIT 1 \gset
SELECT 1 + floor(random() * 1290000)::bigint AS rid \gset
SELECT gen_random_uuid() AS new_id \gset

\echo '=== api: idempotency check'
SELECT EXISTS (SELECT 1 FROM accepted_events WHERE event_id = :'event_id');
EXPLAIN (ANALYZE, BUFFERS) SELECT EXISTS (SELECT 1 FROM accepted_events WHERE event_id = :'event_id');

\echo '=== api: save event_id'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) INSERT INTO accepted_events (event_id) VALUES (:'new_id') ON CONFLICT (event_id) DO NOTHING;
ROLLBACK;

\echo '=== processor: recipient + devices'
SELECT r.recipient_id, r.email, r.email_enabled, r.push_enabled, r.locale, d.device_token, d.platform FROM recipients AS r LEFT JOIN recipient_devices AS d USING (recipient_id) WHERE r.recipient_id = :rid;
EXPLAIN (ANALYZE, BUFFERS) SELECT r.recipient_id, r.email, r.email_enabled, r.push_enabled, r.locale, d.device_token, d.platform FROM recipients AS r LEFT JOIN recipient_devices AS d USING (recipient_id) WHERE r.recipient_id = :rid;

\echo '=== processor: insert notification'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) INSERT INTO notifications (notification_id, event_id, channel, target, status)
VALUES (:'new_id', :'event_id', 'email', 'user1@example.com', 'PENDING') ON CONFLICT (notification_id) DO NOTHING;
ROLLBACK;

\echo '=== worker: status'
SELECT status FROM notifications WHERE notification_id = :'notification_id';
EXPLAIN (ANALYZE, BUFFERS) SELECT status FROM notifications WHERE notification_id = :'notification_id';

\echo '=== worker: mark sent'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) UPDATE notifications SET status = 'SENT', attempts = 1, last_error = NULL, sent_at = now()
WHERE notification_id = :'notification_id' AND status <> 'SENT';
ROLLBACK;

-- EXPLAIN (ANALYZE, BUFFERS) of every SIS #2 query with real values from the seeded data.
-- Each statement runs once before EXPLAIN so the plan is shown warm; writes are rolled back.
\set ON_ERROR_STOP on
\pset pager off

SELECT event_id FROM accepted_events ORDER BY accepted_at DESC LIMIT 1 \gset
SELECT notification_id, created_at FROM notifications WHERE status = 'PENDING' LIMIT 1 \gset
SELECT 1 + floor(random() * 1290000)::bigint AS rid \gset
SELECT gen_random_uuid() AS new_id \gset

\echo '=== api: idempotency check'
SELECT EXISTS (SELECT 1 FROM accepted_events WHERE event_id = :'event_id' AND accepted_at > now() - interval '1 day');
EXPLAIN (ANALYZE, BUFFERS) SELECT EXISTS (SELECT 1 FROM accepted_events WHERE event_id = :'event_id' AND accepted_at > now() - interval '1 day');

\echo '=== api: save event_id'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) INSERT INTO accepted_events (event_id) VALUES (:'new_id') ON CONFLICT (event_id, accepted_at) DO NOTHING;
ROLLBACK;

\echo '=== processor: recipient'
SELECT recipient_id, email, email_enabled, push_enabled, locale FROM recipients WHERE recipient_id = :rid;
EXPLAIN (ANALYZE, BUFFERS) SELECT recipient_id, email, email_enabled, push_enabled, locale FROM recipients WHERE recipient_id = :rid;

\echo '=== processor: devices'
SELECT device_token, platform FROM recipient_devices WHERE recipient_id = :rid;
EXPLAIN (ANALYZE, BUFFERS) SELECT device_token, platform FROM recipient_devices WHERE recipient_id = :rid;

\echo '=== processor: insert notification'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) INSERT INTO notifications (notification_id, event_id, channel, target, status, created_at)
VALUES (:'new_id', :'event_id', 'email', 'user1@example.com', 'PENDING', now()) ON CONFLICT (notification_id, created_at) DO NOTHING;
ROLLBACK;

\echo '=== worker: status'
SELECT status FROM notifications WHERE notification_id = :'notification_id' AND created_at = :'created_at';
EXPLAIN (ANALYZE, BUFFERS) SELECT status FROM notifications WHERE notification_id = :'notification_id' AND created_at = :'created_at';

\echo '=== worker: mark sent'
BEGIN;
EXPLAIN (ANALYZE, BUFFERS) UPDATE notifications SET status = 'SENT', attempts = 1, last_error = NULL, sent_at = now()
WHERE notification_id = :'notification_id' AND created_at = :'created_at' AND status <> 'SENT';
ROLLBACK;

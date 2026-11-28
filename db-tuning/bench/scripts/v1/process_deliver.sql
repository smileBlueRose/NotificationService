-- NS Processor + NS Workers, one event (ns_processor/repository.py, ns_worker/repository.py).
-- Recipient rules match seed.sql: email if rid even, push if rid % 5 <> 0, 2 devices if rid odd.
-- v1: created_at = event time, written by the processor and passed to the worker -> lookups hit 1 partition.
-- Fan-out 1.7 on average; 5 % of sends fail once and go through RETRYING (SIS #1 retry amplification 1.05).
\set rid random(1, 1290000)
\set ea random(1000000000000000, 9999999999999999)
\set eb random(1000000000000000, 9999999999999999)
\set has_email :rid % 2 = 0
\set has_push :rid % 5 <> 0
\set has_push2 :has_push and :rid % 2 = 1
\set n1 random(1000000000000000, 9999999999999999)
\set n2 random(1000000000000000, 9999999999999999)
\set n3 random(1000000000000000, 9999999999999999)
\set nb random(1000000000000000, 9999999999999999)
SELECT recipient_id, email, email_enabled, push_enabled, locale FROM recipients WHERE recipient_id = :rid \gset
SELECT device_token, platform FROM recipient_devices WHERE recipient_id = :rid \aset
\if :has_email or :has_push
BEGIN;
\if :has_email
INSERT INTO notifications (notification_id, event_id, channel, target, status, created_at) VALUES ((:n1::text || :nb::text)::uuid, (:ea::text || :eb::text)::uuid, 'email', :email, 'PENDING', now()) ON CONFLICT (notification_id, created_at) DO NOTHING RETURNING created_at \gset
\endif
\if :has_push
INSERT INTO notifications (notification_id, event_id, channel, target, status, created_at) VALUES ((:n2::text || :nb::text)::uuid, (:ea::text || :eb::text)::uuid, 'push', :device_token, 'PENDING', now()) ON CONFLICT (notification_id, created_at) DO NOTHING RETURNING created_at \gset
\endif
\if :has_push2
INSERT INTO notifications (notification_id, event_id, channel, target, status, created_at) VALUES ((:n3::text || :nb::text)::uuid, (:ea::text || :eb::text)::uuid, 'push', :device_token || '-2', 'PENDING', now()) ON CONFLICT (notification_id, created_at) DO NOTHING RETURNING created_at \gset
\endif
COMMIT;
\endif
\if :has_email
\set fail random(1, 100) <= 5
SELECT status FROM notifications WHERE notification_id = (:n1::text || :nb::text)::uuid AND created_at = :created_at;
\if :fail
UPDATE notifications SET status = 'RETRYING', attempts = 1, last_error = 'provider returned 500' WHERE notification_id = (:n1::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
SELECT status FROM notifications WHERE notification_id = (:n1::text || :nb::text)::uuid AND created_at = :created_at;
UPDATE notifications SET status = 'SENT', attempts = 2, last_error = NULL, sent_at = now() WHERE notification_id = (:n1::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\else
UPDATE notifications SET status = 'SENT', attempts = 1, last_error = NULL, sent_at = now() WHERE notification_id = (:n1::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\endif
\endif
\if :has_push
\set fail random(1, 100) <= 5
SELECT status FROM notifications WHERE notification_id = (:n2::text || :nb::text)::uuid AND created_at = :created_at;
\if :fail
UPDATE notifications SET status = 'RETRYING', attempts = 1, last_error = 'provider returned 500' WHERE notification_id = (:n2::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
SELECT status FROM notifications WHERE notification_id = (:n2::text || :nb::text)::uuid AND created_at = :created_at;
UPDATE notifications SET status = 'SENT', attempts = 2, last_error = NULL, sent_at = now() WHERE notification_id = (:n2::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\else
UPDATE notifications SET status = 'SENT', attempts = 1, last_error = NULL, sent_at = now() WHERE notification_id = (:n2::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\endif
\endif
\if :has_push2
\set fail random(1, 100) <= 5
SELECT status FROM notifications WHERE notification_id = (:n3::text || :nb::text)::uuid AND created_at = :created_at;
\if :fail
UPDATE notifications SET status = 'RETRYING', attempts = 1, last_error = 'provider returned 500' WHERE notification_id = (:n3::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
SELECT status FROM notifications WHERE notification_id = (:n3::text || :nb::text)::uuid AND created_at = :created_at;
UPDATE notifications SET status = 'SENT', attempts = 2, last_error = NULL, sent_at = now() WHERE notification_id = (:n3::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\else
UPDATE notifications SET status = 'SENT', attempts = 1, last_error = NULL, sent_at = now() WHERE notification_id = (:n3::text || :nb::text)::uuid AND created_at = :created_at AND status <> 'SENT';
\endif
\endif

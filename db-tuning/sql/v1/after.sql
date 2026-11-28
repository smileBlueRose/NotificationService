-- Same rows as v0, inserted in the same (random UUID) order, so indexes grow the same way.
SET wal_compression = lz4;
INSERT INTO accepted_events SELECT * FROM accepted_events_v0;
INSERT INTO notifications SELECT * FROM notifications_v0;
DROP TABLE accepted_events_v0, notifications_v0;
VACUUM ANALYZE accepted_events;
VACUUM ANALYZE notifications;

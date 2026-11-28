-- v1 is built from a clone of golden_v0: move the v0 tables aside, schema.sql creates the partitioned ones.
ALTER TABLE notifications RENAME TO notifications_v0;
ALTER INDEX notifications_pkey RENAME TO notifications_v0_pkey;
ALTER TABLE accepted_events RENAME TO accepted_events_v0;
ALTER INDEX accepted_events_pkey RENAME TO accepted_events_v0_pkey;

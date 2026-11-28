-- 30-day TTL with daily partitions: detach the oldest day without blocking live queries, then drop its files.
-- :part = 'YYYYMMDD' suffix of the partition.
\set ON_ERROR_STOP on
\timing on
\set notifications_part notifications_ :part
\set accepted_part accepted_events_ :part
ALTER TABLE notifications DETACH PARTITION :notifications_part CONCURRENTLY;
DROP TABLE :notifications_part;
ALTER TABLE accepted_events DETACH PARTITION :accepted_part CONCURRENTLY;
DROP TABLE :accepted_part;

-- 30-day TTL without partitions: delete the oldest day row by row. :day = 'YYYY-MM-DD'.
\set ON_ERROR_STOP on
\timing on
DELETE FROM notifications WHERE created_at >= :'day'::date AND created_at < :'day'::date + 1;
DELETE FROM accepted_events WHERE accepted_at >= :'day'::date AND accepted_at < :'day'::date + 1;

-- NS API, one event (ns_api/repository.py): idempotency check, then save event_id.
-- event_id: 32 random decimal digits, valid UUID hex, spread over the whole key space like UUID v4.
\set ea random(1000000000000000, 9999999999999999)
\set eb random(1000000000000000, 9999999999999999)
SELECT EXISTS (SELECT 1 FROM accepted_events WHERE event_id = (:ea::text || :eb::text)::uuid);
INSERT INTO accepted_events (event_id) VALUES ((:ea::text || :eb::text)::uuid) ON CONFLICT (event_id) DO NOTHING;

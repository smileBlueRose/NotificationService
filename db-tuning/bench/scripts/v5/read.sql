-- v5 reader: the processor reads of one event (ns_processor/repository.py), primary or replica.
\set rid random(1, 1290000)
SELECT recipient_id, email, email_enabled, push_enabled, locale FROM recipients WHERE recipient_id = :rid;
SELECT device_token, platform FROM recipient_devices WHERE recipient_id = :rid;

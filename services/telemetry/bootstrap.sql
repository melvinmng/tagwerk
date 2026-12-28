-- Load local Compose secrets directly. No password is passed in command arguments or SQL input.
DO $bootstrap$
DECLARE
    login text;
    value text;
BEGIN
    FOREACH login IN ARRAY ARRAY['ingest', 'maintenance', 'report'] LOOP
        value := btrim(pg_read_file('/run/secrets/db_' || login), E'\n\r ');
        IF length(value) < 32 THEN RAISE EXCEPTION 'Missing login secret'; END IF;
        EXECUTE format('ALTER ROLE %I LOGIN PASSWORD %L', 'tw_' || login, value);
    END LOOP;
END;
$bootstrap$;

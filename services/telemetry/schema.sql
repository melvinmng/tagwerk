-- Install in a dedicated database as the database owner. The three roles receive distinct login secrets at bootstrap.
BEGIN;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
CREATE ROLE tw_ingest;
CREATE ROLE tw_maintenance;
CREATE ROLE tw_report;
CREATE SCHEMA metrics;
REVOKE ALL ON SCHEMA metrics FROM PUBLIC;
GRANT USAGE ON SCHEMA metrics TO tw_ingest, tw_maintenance, tw_report;

CREATE TABLE metrics.samples (
    received date NOT NULL,
    session uuid NOT NULL,
    seq smallint NOT NULL CHECK (seq BETWEEN 1 AND 120),
    step smallint NOT NULL CHECK (step BETWEEN 0 AND 239),
    channel text NOT NULL CHECK (channel IN ('usage', 'diagnostics')),
    version text NOT NULL CHECK (version ~ '^[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?$'),
    build integer NOT NULL CHECK (build BETWEEN 1 AND 999999),
    kind text NOT NULL,
    duration text CHECK (duration IN ('lt250','lt1000','lt3000','lt10000','gte10000')),
    PRIMARY KEY (session, seq),
    CHECK ((channel = 'diagnostics' AND duration IS NOT NULL AND kind IN (
        'planner_unavailable','planner_response','proposal_write','task_write','reminder_write',
        'calendar_write','sync_offline','sync_denied','sync_service'
    )) OR (channel = 'usage' AND (
        (duration IS NOT NULL AND kind IN ('day_generated','assisted_generated','task_saved','calendar_saved','sync_completed'))
        OR (duration IS NULL AND kind IN (
            'day_empty','day_cancelled','assisted_empty','assisted_cancelled','assisted_failed','proposal_accepted',
            'proposal_discarded','proposal_failed','task_cancelled','task_failed','calendar_system_saved',
            'calendar_cancelled','calendar_failed','sync_cancelled','sync_failed'
        ))
    )))
);
CREATE INDEX samples_by_day ON metrics.samples(received);
CREATE TABLE metrics.daily (
    period date NOT NULL,
    version text NOT NULL,
    build integer NOT NULL,
    channel text NOT NULL,
    kind text NOT NULL,
    n bigint NOT NULL CHECK (n > 0),
    histogram bigint[],
    PRIMARY KEY (period, version, build, channel, kind)
);
CREATE TABLE metrics.monthly (LIKE metrics.daily INCLUDING ALL);
CREATE TABLE metrics.health (
    id boolean PRIMARY KEY DEFAULT true CHECK (id),
    maintained_at timestamptz NOT NULL
);
CREATE TABLE metrics.budget (
    received date PRIMARY KEY,
    n integer NOT NULL
);

-- No read path for the ingestion login. Serialize the small bounded writes with the day rollover.
CREATE FUNCTION metrics.accept_batch(p_session uuid, p_channel text, p_version text, p_build integer, p_events jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, metrics, pg_temp AS $$
DECLARE
    today date;
    inserted integer;
BEGIN
    PERFORM pg_advisory_xact_lock(734210);
    today := (clock_timestamp() AT TIME ZONE 'UTC')::date;
    IF NOT EXISTS (SELECT FROM metrics.health WHERE maintained_at > clock_timestamp() - interval '24 hours') THEN
        RETURN false;
    END IF;
    IF jsonb_array_length(p_events) NOT BETWEEN 1 AND 20 THEN
        RAISE EXCEPTION 'Invalid batch';
    END IF;
    IF EXISTS (
        SELECT FROM metrics.samples WHERE session = p_session AND
            ((channel, version, build) IS DISTINCT FROM (p_channel, p_version, p_build) OR received < today - 7)
    ) THEN
        RAISE EXCEPTION 'Inconsistent session';
    END IF;
    INSERT INTO metrics.samples(received, session, seq, step, channel, version, build, kind, duration)
    SELECT today, p_session, e.seq, e."offset", p_channel, p_version, p_build, e.kind, e.duration
    FROM jsonb_to_recordset(p_events) AS e(seq smallint, "offset" smallint, kind text, duration text)
    ON CONFLICT (session, seq) DO NOTHING;
    GET DIAGNOSTICS inserted = ROW_COUNT;
    IF inserted > 0 THEN
        INSERT INTO metrics.budget VALUES (today, inserted)
        ON CONFLICT (received) DO UPDATE SET n = metrics.budget.n + EXCLUDED.n;
        IF (SELECT n FROM metrics.budget WHERE received = today) > 20000 THEN
            RAISE EXCEPTION 'Daily limit' USING ERRCODE = 'P0002';
        END IF;
    END IF;
    RETURN true;
END;
$$;

-- Freeze closed UTC days. Withhold an entire usage family if any observed outcome is too sparse.
-- Only publish a latency histogram when every occupied bin is safe. Diagnostic durations never leave this schema.
CREATE FUNCTION metrics.maintain() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, metrics, pg_temp AS $$
DECLARE
    today date;
    month_start date;
BEGIN
    PERFORM pg_advisory_xact_lock(734210);
    today := (clock_timestamp() AT TIME ZONE 'UTC')::date;
    month_start := date_trunc('month', today::timestamp)::date;

    WITH bins AS (
        SELECT received, version, build, channel, kind, duration,
               count(*) AS n, count(DISTINCT session) AS sessions
        FROM metrics.samples
        WHERE received < today AND received >= today - 21
        GROUP BY received, version, build, channel, kind, duration
    ), outcomes AS (
        SELECT received, version, build, channel, kind,
               count(DISTINCT session) AS sessions,
               CASE WHEN channel = 'usage' THEN split_part(kind,'_',1) ELSE kind END AS family
        FROM metrics.samples
        WHERE received < today AND received >= today - 21
        GROUP BY received, version, build, channel, kind
    ), eligible AS (
        SELECT *, min(sessions) OVER (PARTITION BY received, version, build, channel, family) AS smallest
        FROM outcomes
    )
    INSERT INTO metrics.daily
    SELECT b.received, b.version, b.build, b.channel, b.kind, sum(b.n),
        CASE WHEN b.channel = 'usage' AND count(b.duration) > 0 AND min(b.sessions) >= 10 THEN
            ARRAY[
                coalesce(sum(b.n) FILTER (WHERE duration = 'lt250'), 0),
                coalesce(sum(b.n) FILTER (WHERE duration = 'lt1000'), 0),
                coalesce(sum(b.n) FILTER (WHERE duration = 'lt3000'), 0),
                coalesce(sum(b.n) FILTER (WHERE duration = 'lt10000'), 0),
                coalesce(sum(b.n) FILTER (WHERE duration = 'gte10000'), 0)
            ]::bigint[]
        END
    FROM bins b JOIN eligible e USING (received, version, build, channel, kind)
    WHERE e.smallest >= 10
    GROUP BY b.received, b.version, b.build, b.channel, b.kind
    ON CONFLICT DO NOTHING;

    -- Rebuild a complete closed month from the very same released daily cells, with no residual category.
    INSERT INTO metrics.monthly
    SELECT month_start - interval '1 month', version, build, channel, kind, sum(n),
        CASE WHEN count(histogram) > 0 THEN
            ARRAY[sum(histogram[1]), sum(histogram[2]), sum(histogram[3]), sum(histogram[4]), sum(histogram[5])]::bigint[]
        END
    FROM metrics.daily
    WHERE period >= month_start - interval '1 month' AND period < month_start
    GROUP BY version, build, channel, kind
    ON CONFLICT DO NOTHING;

    -- Leave safety margins for the hourly sweep. There are no raw or aggregate database backups.
    DELETE FROM metrics.samples WHERE received <= today - 21;
    DELETE FROM metrics.budget WHERE received < today;
    DELETE FROM metrics.daily WHERE period <= today - 89;
    DELETE FROM metrics.monthly WHERE period < month_start - interval '22 months';
    INSERT INTO metrics.health(maintained_at) VALUES (clock_timestamp())
        ON CONFLICT (id) DO UPDATE SET maintained_at = EXCLUDED.maintained_at;
END;
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA metrics FROM PUBLIC;
GRANT EXECUTE ON FUNCTION metrics.accept_batch TO tw_ingest;
GRANT EXECUTE ON FUNCTION metrics.maintain TO tw_maintenance;
GRANT SELECT ON metrics.daily, metrics.monthly, metrics.health TO tw_report, tw_maintenance;
SELECT metrics.maintain();
COMMIT;

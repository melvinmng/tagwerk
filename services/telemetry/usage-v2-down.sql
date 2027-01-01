-- Owner only, offline. Keep the immutable v1 bootstrap and the existing deployment guard.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT pg_advisory_xact_lock(734210);
LOCK TABLE metrics.samples, metrics.daily, metrics.monthly IN ACCESS EXCLUSIVE MODE;
-- Never discard samples or hide retained history to downgrade.
DO $$
BEGIN
    IF EXISTS (SELECT FROM metrics.samples WHERE kind LIKE 'v2%')
       OR EXISTS (SELECT FROM metrics.daily WHERE kind LIKE 'v2%')
       OR EXISTS (SELECT FROM metrics.monthly WHERE kind LIKE 'v2%') THEN
        RAISE EXCEPTION 'Usage v2 data still retained';
    END IF;
END;
$$;
ALTER TABLE metrics.samples ADD CONSTRAINT samples_check CHECK ((channel = 'diagnostics' AND duration IS NOT NULL AND kind IN (
        'planner_unavailable','planner_response','proposal_write','task_write','reminder_write',
        'calendar_write','sync_offline','sync_denied','sync_service'
    )) OR (channel = 'usage' AND (
        (duration IS NOT NULL AND kind IN ('day_generated','assisted_generated','task_saved','calendar_saved','sync_completed'))
        OR (duration IS NULL AND kind IN (
            'day_empty','day_cancelled','assisted_empty','assisted_cancelled','assisted_failed','proposal_accepted',
            'proposal_discarded','proposal_failed','task_cancelled','task_failed','calendar_system_saved',
            'calendar_cancelled','calendar_failed','sync_cancelled','sync_failed'
        ))
    )));
ALTER TABLE metrics.samples DROP CONSTRAINT samples_usage_v2;
COMMIT;

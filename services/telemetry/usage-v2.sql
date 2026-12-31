-- Owner only, offline. Keep the immutable v1 bootstrap and the existing deployment guard.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT pg_advisory_xact_lock(734210);
LOCK TABLE metrics.samples, metrics.daily, metrics.monthly IN ACCESS EXCLUSIVE MODE;
ALTER TABLE metrics.samples ADD CONSTRAINT samples_usage_v2 CHECK ((channel = 'diagnostics' AND duration IS NOT NULL AND kind IN (
        'planner_unavailable','planner_response','proposal_write','task_write','reminder_write',
        'calendar_write','sync_offline','sync_denied','sync_service'
    )) OR (channel = 'usage' AND (
        (duration IS NOT NULL AND kind IN ('day_generated','assisted_generated','task_saved','calendar_saved','sync_completed'))
        OR (duration IS NULL AND kind IN (
            'day_empty','day_cancelled','assisted_empty','assisted_cancelled','assisted_failed','proposal_accepted',
            'proposal_discarded','proposal_failed','task_cancelled','task_failed','calendar_system_saved',
            'calendar_cancelled','calendar_failed','sync_cancelled','sync_failed'
        ))
    ))
    OR (channel = 'usage' AND (
        (duration IS NOT NULL AND kind IN (
        'v2assisted_generated', 'v2calendar_saved', 'v2day_generated', 'v2sync_completed',
        'v2task_saved'
        )) OR (duration IS NULL AND kind IN (
        'v2alarm_delete', 'v2alarm_save', 'v2alarm_toggle', 'v2assistant_open',
        'v2assisted_cancelled', 'v2assisted_empty', 'v2assisted_failed', 'v2backup_export',
        'v2backup_restore', 'v2calendar_cancelled', 'v2calendar_failed', 'v2calendar_system_saved',
        'v2day_cancelled', 'v2day_empty', 'v2events_create', 'v2events_deadline',
        'v2events_delete', 'v2events_import', 'v2events_remind', 'v2events_time',
        'v2focus_finish', 'v2focus_pause', 'v2focus_resume', 'v2focus_settings',
        'v2focus_start', 'v2inbox_github', 'v2inbox_jira', 'v2inbox_personal',
        'v2labels_assign', 'v2labels_create', 'v2labels_delete', 'v2labels_edit',
        'v2labels_open', 'v2labels_remove', 'v2planning_assign', 'v2planning_assisted',
        'v2planning_block', 'v2planning_probe', 'v2planning_travel', 'v2planning_workday',
        'v2projects_board', 'v2projects_detail', 'v2projects_move', 'v2projects_overview',
        'v2proposal_accepted', 'v2proposal_discarded', 'v2proposal_failed', 'v2reminders_edit',
        'v2remote_assign', 'v2remote_create', 'v2remote_jira', 'v2remote_personal',
        'v2search_event', 'v2search_online', 'v2search_open', 'v2search_settings',
        'v2search_task', 'v2settings_backup', 'v2settings_language', 'v2settings_modules',
        'v2settings_planner', 'v2settings_quiet', 'v2settings_reminders', 'v2settings_schedule',
        'v2settings_shortcuts', 'v2setup_finish', 'v2shopping_add', 'v2shopping_check',
        'v2shopping_open', 'v2shopping_sort', 'v2shopping_translate', 'v2sources_calendars',
        'v2sources_github', 'v2sources_jira', 'v2sources_reminders', 'v2sync_cancelled',
        'v2sync_failed', 'v2tabs_plan', 'v2tabs_plugins', 'v2tabs_settings',
        'v2tabs_tasks', 'v2task_cancelled', 'v2task_failed', 'v2tasks_bulk',
        'v2tasks_complete', 'v2tasks_delete', 'v2tasks_edit', 'v2tasks_filter',
        'v2tasks_postpone', 'v2tasks_wait', 'v2view_date', 'v2view_day',
        'v2view_month', 'v2view_week'
        ))
    )));
ALTER TABLE metrics.samples DROP CONSTRAINT samples_check;
COMMIT;

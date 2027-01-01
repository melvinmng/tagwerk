import type { Summary } from './data.ts'

type Item = { kind: string; label: string; unit: 'once' | 'request' | 'outcome' }
type Group = { key: string; title: string; schema: number; items: Item[] }

export const units = { once: 'Once per session', request: 'Request', outcome: 'Outcome' }
export const catalog: Group[] = [
  { key: 'day', title: 'Day planning', schema: 1, items: [
    { kind: 'day_generated', label: 'New proposals', unit: 'outcome' },
    { kind: 'day_empty', label: 'No new proposal', unit: 'outcome' },
    { kind: 'day_cancelled', label: 'Cancelled', unit: 'outcome' },
  ] },
  { key: 'assisted', title: 'Assisted planning', schema: 1, items: [
    { kind: 'assisted_generated', label: 'New proposals', unit: 'outcome' },
    { kind: 'assisted_empty', label: 'No new proposal', unit: 'outcome' },
    { kind: 'assisted_cancelled', label: 'Cancelled', unit: 'outcome' },
    { kind: 'assisted_failed', label: 'Failed', unit: 'outcome' },
  ] },
  { key: 'proposal', title: 'Proposal decisions', schema: 1, items: [
    { kind: 'proposal_accepted', label: 'Applied', unit: 'outcome' },
    { kind: 'proposal_discarded', label: 'Discarded', unit: 'outcome' },
    { kind: 'proposal_failed', label: 'Failed', unit: 'outcome' },
  ] },
  { key: 'task', title: 'Task capture', schema: 1, items: [
    { kind: 'task_saved', label: 'Saved', unit: 'outcome' },
    { kind: 'task_cancelled', label: 'Cancelled', unit: 'outcome' },
    { kind: 'task_failed', label: 'Failed', unit: 'outcome' },
  ] },
  { key: 'calendar', title: 'Calendar editor', schema: 1, items: [
    { kind: 'calendar_saved', label: 'Saved', unit: 'outcome' },
    { kind: 'calendar_system_saved', label: 'Saved in system editor', unit: 'outcome' },
    { kind: 'calendar_cancelled', label: 'Cancelled', unit: 'outcome' },
    { kind: 'calendar_failed', label: 'Failed', unit: 'outcome' },
  ] },
  { key: 'sync', title: 'Manual sync', schema: 1, items: [
    { kind: 'sync_completed', label: 'Completed', unit: 'outcome' },
    { kind: 'sync_cancelled', label: 'Cancelled', unit: 'outcome' },
    { kind: 'sync_failed', label: 'Failed', unit: 'outcome' },
  ] },
  { key: 'tabs', title: 'Tab changes', schema: 2, items: [
    { kind: 'tabs_plan', label: 'Plan', unit: 'once' },
    { kind: 'tabs_tasks', label: 'Tasks', unit: 'once' },
    { kind: 'tabs_plugins', label: 'Plugins', unit: 'once' },
    { kind: 'tabs_settings', label: 'Settings', unit: 'once' },
  ] },
  { key: 'view', title: 'Plan views', schema: 2, items: [
    { kind: 'view_day', label: 'Day', unit: 'once' },
    { kind: 'view_week', label: 'Week', unit: 'once' },
    { kind: 'view_month', label: 'Month', unit: 'once' },
    { kind: 'view_date', label: 'Jump to date', unit: 'request' },
  ] },
  { key: 'planning', title: 'Planning tools', schema: 2, items: [
    { kind: 'planning_assign', label: 'Assign a day', unit: 'request' },
    { kind: 'planning_workday', label: 'Change work hours', unit: 'request' },
    { kind: 'planning_block', label: 'Place or move block', unit: 'request' },
    { kind: 'planning_travel', label: 'Travel override', unit: 'request' },
    { kind: 'planning_probe', label: 'Confirm preview', unit: 'request' },
    { kind: 'planning_assisted', label: 'Assisted period or task', unit: 'request' },
  ] },
  { key: 'tasks', title: 'Task actions', schema: 2, items: [
    { kind: 'tasks_filter', label: 'Change task source or service filter', unit: 'once' },
    { kind: 'tasks_edit', label: 'Save edit', unit: 'request' },
    { kind: 'tasks_complete', label: 'Complete', unit: 'request' },
    { kind: 'tasks_postpone', label: 'Change due date', unit: 'request' },
    { kind: 'tasks_delete', label: 'Delete', unit: 'request' },
    { kind: 'tasks_bulk', label: 'Bulk action', unit: 'request' },
    { kind: 'tasks_wait', label: 'Save waiting status', unit: 'request' },
  ] },
  { key: 'search', title: 'Search', schema: 2, items: [
    { kind: 'search_open', label: 'Open search', unit: 'once' },
    { kind: 'search_task', label: 'Open task', unit: 'request' },
    { kind: 'search_event', label: 'Open event', unit: 'request' },
    { kind: 'search_online', label: 'Search GitHub', unit: 'request' },
    { kind: 'search_settings', label: 'Select settings result', unit: 'request' },
  ] },
  { key: 'sources', title: 'Source selection', schema: 2, items: [
    { kind: 'sources_calendars', label: 'Calendars', unit: 'once' },
    { kind: 'sources_reminders', label: 'Reminder lists', unit: 'once' },
    { kind: 'sources_github', label: 'GitHub projects', unit: 'once' },
    { kind: 'sources_jira', label: 'Jira scope', unit: 'once' },
  ] },
  { key: 'projects', title: 'Projects', schema: 2, items: [
    { kind: 'projects_overview', label: 'Overview', unit: 'once' },
    { kind: 'projects_detail', label: 'Detail', unit: 'once' },
    { kind: 'projects_board', label: 'Board', unit: 'once' },
    { kind: 'projects_move', label: 'Move card', unit: 'request' },
  ] },
  { key: 'inbox', title: 'Inboxes', schema: 2, items: [
    { kind: 'inbox_github', label: 'GitHub', unit: 'once' },
    { kind: 'inbox_personal', label: 'Personal GitHub', unit: 'once' },
    { kind: 'inbox_jira', label: 'Jira', unit: 'once' },
  ] },
  { key: 'focus', title: 'Focus timer', schema: 2, items: [
    { kind: 'focus_start', label: 'Start or restart', unit: 'request' },
    { kind: 'focus_pause', label: 'Pause', unit: 'request' },
    { kind: 'focus_resume', label: 'Resume', unit: 'request' },
    { kind: 'focus_finish', label: 'Finish or stop', unit: 'request' },
    { kind: 'focus_settings', label: 'Change timer settings', unit: 'once' },
  ] },
  { key: 'labels', title: 'GitHub labels', schema: 2, items: [
    { kind: 'labels_open', label: 'Open label picker', unit: 'once' },
    { kind: 'labels_assign', label: 'Select label on draft or issue', unit: 'once' },
    { kind: 'labels_remove', label: 'Deselect label on draft or issue', unit: 'once' },
    { kind: 'labels_create', label: 'Create repository label', unit: 'request' },
    { kind: 'labels_edit', label: 'Edit repository label', unit: 'request' },
    { kind: 'labels_delete', label: 'Delete repository label', unit: 'request' },
  ] },
  { key: 'alarm', title: 'Alarms', schema: 2, items: [
    { kind: 'alarm_save', label: 'Save alarm', unit: 'request' },
    { kind: 'alarm_toggle', label: 'Toggle alarm', unit: 'request' },
    { kind: 'alarm_delete', label: 'Delete alarm', unit: 'request' },
  ] },
  { key: 'shopping', title: 'Shopping list', schema: 2, items: [
    { kind: 'shopping_open', label: 'Open list', unit: 'once' },
    { kind: 'shopping_add', label: 'Add batch', unit: 'request' },
    { kind: 'shopping_check', label: 'Check or reopen', unit: 'request' },
    { kind: 'shopping_sort', label: 'Sort', unit: 'request' },
    { kind: 'shopping_translate', label: 'Translate', unit: 'request' },
  ] },
  { key: 'settings', title: 'Settings pages', schema: 2, items: [
    { kind: 'settings_modules', label: 'Modules', unit: 'once' },
    { kind: 'settings_language', label: 'Languages', unit: 'once' },
    { kind: 'settings_schedule', label: 'Working hours', unit: 'once' },
    { kind: 'settings_reminders', label: 'Reminder defaults', unit: 'once' },
    { kind: 'settings_quiet', label: 'Quiet hours', unit: 'once' },
    { kind: 'settings_planner', label: 'Day planner', unit: 'once' },
    { kind: 'settings_shortcuts', label: 'Shortcuts', unit: 'once' },
    { kind: 'settings_backup', label: 'Backup', unit: 'once' },
  ] },
  { key: 'backup', title: 'Backup', schema: 2, items: [
    { kind: 'backup_export', label: 'Prepare export', unit: 'request' },
    { kind: 'backup_restore', label: 'Confirm restore', unit: 'request' },
  ] },
  { key: 'setup', title: 'Setup', schema: 2, items: [
    { kind: 'setup_finish', label: 'Complete setup', unit: 'outcome' },
  ] },
  { key: 'events', title: 'Calendar actions', schema: 2, items: [
    { kind: 'events_remind', label: 'Save reminders', unit: 'request' },
    { kind: 'events_deadline', label: 'Change deadline mark', unit: 'request' },
    { kind: 'events_time', label: 'Change time', unit: 'request' },
    { kind: 'events_delete', label: 'Delete event', unit: 'request' },
    { kind: 'events_create', label: 'Create calendar', unit: 'request' },
    { kind: 'events_import', label: 'Import event', unit: 'request' },
  ] },
  { key: 'remote', title: 'Project actions', schema: 2, items: [
    { kind: 'remote_assign', label: 'GitHub assignment', unit: 'request' },
    { kind: 'remote_personal', label: 'GitHub personal plan', unit: 'request' },
    { kind: 'remote_jira', label: 'Jira assignment', unit: 'request' },
    { kind: 'remote_create', label: 'Create from project or search', unit: 'request' },
  ] },
  { key: 'assistant', title: 'Assistant', schema: 2, items: [
    { kind: 'assistant_open', label: 'Open from general toolbar', unit: 'once' },
  ] },
  { key: 'reminders', title: 'Reminders', schema: 2, items: [
    { kind: 'reminders_edit', label: 'Edit offset', unit: 'once' },
  ] },
]

// Only the release of a sibling outcome proves that a family was observable.
// Never expose whether an unreleased group contained a small number of events.
export function count(summary: Summary, group: Group, synthetic: boolean, kind?: string) {
  const family = summary.features.find(row => row.key === group.key)
  if (family) return kind ? summary.outcomes[kind] ?? 0 : family.n
  const required = group.key === 'calendar' && !synthetic ? 2 : group.schema
  if (summary.usageSchemas.length && summary.usageSchemas.every(schema => schema < required)) return 'Outside scope'
  return '—'
}

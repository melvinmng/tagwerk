export type Rate = { num: number; den: number }
export type RateName = 'planning' | 'adoption' | 'cancellation'
export type Rates = Record<RateName, Rate | null>
export type Timing = { kind: string; n: number; median: string; p95: string; bins: number[] }
export type Summary = {
  usageSchemas: number[]
  actions: number
  features: { key: string; n: number }[]
  outcomes: Record<string, number>
  errors: { kind: string; n: number; days: number }[]
  rates: Rates
  timings: Timing[]
  activity: { date: string; n: number }[]
}
export type Build = Summary & { version: string; build: number }
export type Period = { start: string; end: string; summary: Summary; builds: Build[] }
type Change = { current: string; previous: string }
export type Finding = { id: string; signal: string } & (
  | { category: 'weekly'; evidence: { start: string; actions: number; rates: Rates } }
  | { category: 'recurring'; evidence: { days: number; n: number } }
  | { category: 'rate'; evidence: Change & { before: Rate; after: Rate } }
  | { category: 'latency'; evidence: Change & { before: string; after: string; beforeN: number; afterN: number } }
)
export type Report = {
  state: 'ready' | 'held' | 'stale'
  through: string
  synthetic: boolean
  services: string[]
  windows: Record<string, Period>
  months: { month: string; actions: number; rates: Rates }[]
  limits: { sessions: number; rate: number; timing: number; comparison: number }
  findings: Finding[]
}

export const names: Record<string, string> = {
  day: 'Day planning', assisted: 'Assisted planning', task: 'Task capture',
  calendar: 'Calendar', sync: 'Manual sync', proposal: 'Proposal decisions',
  day_generated: 'Day planning', assisted_generated: 'Assisted planning',
  task_saved: 'Task save', calendar_saved: 'Calendar save', sync_completed: 'Manual sync',
  planner_unavailable: 'Planning service unavailable', planner_response: 'Invalid planning response',
  proposal_write: 'Applying a proposal', task_write: 'Saving a task', reminder_write: 'Saving reminders',
  calendar_write: 'Saving a calendar event', sync_offline: 'Sync offline',
  sync_denied: 'Sync access unavailable', sync_service: 'Sync service error',
  planning: 'Planning success', adoption: 'Proposal acceptance', cancellation: 'Cancellation',
  edge: 'Private TLS access', ingest: 'Event intake', report: 'Reporting or retention', watchdog: 'Service monitor', review: 'Scheduled report checks',
}
export const buckets: Record<string, string> = {
  lt250: '<250 ms', lt1000: '250 ms–<1 s', lt3000: '1–<3 s', lt10000: '3–<10 s', gte10000: '≥10 s',
}
export const rateNames: RateName[] = ['planning', 'adoption', 'cancellation']
export const number = (value: number) => value.toLocaleString('en-GB')
export const percent = (rate: Rate | null) => rate ? (rate.num / rate.den * 100).toFixed(1) + '%' : '—'
export const label = (build: Build) => build.version + ' (' + build.build + ')'
export const date = (iso: string, monthOnly = false) => new Date(iso + 'T00:00:00Z').toLocaleDateString('en-GB', {
  day: monthOnly ? undefined : 'numeric', month: 'short', year: monthOnly ? 'numeric' : undefined, timeZone: 'UTC',
})
export const specificRate = (rate: Rate | null) => rate
  ? percent(rate) + ' (' + number(rate.num) + '/' + number(rate.den) + ')' : 'withheld'

export function series(period: Period, selection: Summary) {
  const values = new Map(selection.activity.map(row => [row.date, row.n]))
  const first = Date.parse(period.start + 'T00:00:00Z')
  const last = Date.parse(period.end + 'T00:00:00Z')
  return Array.from({ length: 1 + Math.round((last - first) / 86400000) }, (_, index) => {
    const day = new Date(first + index * 86400000).toISOString().slice(0, 10)
    return { day, count: values.get(day) }
  })
}

export function evidence(item: Finding) {
  const name = names[item.signal]
  switch (item.category) {
    case 'weekly': {
      const { actions, rates, start } = item.evidence
      const facts = rateNames.map(key => names[key] + ' ' + specificRate(rates[key]))
      return { title: 'Week of ' + date(start), text: number(actions) + ' released actions. ' + facts.join('. ') + '.' }
    }
    case 'recurring': {
      const { days, n } = item.evidence
      return { title: name, text: number(n) + ' reports across ' + days + ' of the last 7 closed days.' }
    }
    case 'rate': {
      const { before, after, previous, current } = item.evidence
      return { title: name + ' changed', text: previous + ' recorded ' + specificRate(before) + ' and ' +
        current + ' recorded ' + specificRate(after) + ' over the last 28 closed days.' }
    }
    case 'latency': {
      const { before, after, previous, current, beforeN, afterN } = item.evidence
      return { title: name + ' slowed down', text: 'P95 rose from ' + buckets[before] + ' in ' + previous +
        ' (n=' + number(beforeN) + ') to ' + buckets[after] + ' in ' + current + ' (n=' + number(afterN) +
        ') over the last 28 closed days.' }
    }
  }
}

export function draft(item: Finding, through: string, synthetic: boolean) {
  const { title, text } = evidence(item)
  return [
    '# ' + (synthetic ? '[Synthetic test] ' : '') + title,
    '', '## Observed through ' + through + ' UTC', '', text,
    '', 'Only eligible, closed aggregates are included. Events can repeat within a session. ' +
    'This signal alone does not establish a regression or its cause.',
    '', '## Verification', '',
    '- [ ] Reproduce with synthetic inputs in the affected build.',
    '- [ ] Compare the same workflow in the previous build.',
    '- [ ] Add a regression test and confirm the result before closing.',
    '', 'Review key ' + item.id, '',
  ].join('\n')
}

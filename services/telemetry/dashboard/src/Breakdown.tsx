import { useState } from 'react'
import { buckets, date, label, names, number, percent, rateNames, specificRate } from './data.ts'
import type { Period, Report, Summary } from './data.ts'

import { catalog, count, units } from './catalog.ts'

function value(n: string | number) {
  return typeof n === 'number' ? number(n) : n
}

export function Breakdown({ summary, synthetic }: { summary: Summary; synthetic: boolean }) {
  const [query, setQuery] = useState('')
  const totals = new Map(summary.features.map(row => [row.key, row.n]))
  const sorted = catalog.filter(group => [group.title, ...group.items.map(item => item.label)]
    .some(term => term.toLowerCase().includes(query.trim().toLowerCase())))
    .sort((a,b) => (totals.get(b.key) ?? 0) - (totals.get(a.key) ?? 0))
  const max = Math.max(1, ...totals.values())
  return <div className="breakdown" id="features">
    <section>
      <h2>Feature use</h2>
      <p>Expand a group for the counting unit. Requests include failed attempts.
        Entries count at most once per kind per session. A workflow can use several features.</p>
      <p>0 means no such outcome in released cells of that group. — means missing or withheld.
        Outside scope means no supporting usage schema in the released sample.</p>
      <label className="catalogSearch">Filter features
        <input type="search" value={query} onChange={event => setQuery(event.target.value)} />
      </label>
      {!sorted.length && <p className="empty">No matching feature.</p>}
      {sorted.map(group => {
        const n = count(summary, group, synthetic)
        return <details className="feature" key={group.key}>
          <summary>
            <span>{group.title}</span>
            <svg width="100%" height="8" aria-hidden="true">
              {typeof n === 'number' && <>
                <rect rx="4" width="100%" height="8" className="rail" />
                <rect rx="4" width={n / max * 100 + '%'} height="8" />
              </>}
            </svg>
            <strong>{value(n)}</strong>
          </summary>
          <dl>{group.items.map(item => <div key={item.kind}>
            <dt>{item.label}<small>{units[item.unit]}</small></dt>
            <dd>{value(count(summary, group, synthetic, item.kind))}</dd>
          </div>)}</dl>
        </details>
      })}
    </section>
    <div>
      <section>
        <h2>Coverage</h2>
        <p>iPhone foreground only. Released usage schemas {summary.usageSchemas.join(', ') || '—'}.
          V1 covers day planning, proposals, task capture and manual sync. Calendar in v1 is synthetic only.
          V2 adds the other groups. Compare like actions across builds.</p>
        <p>Log and health, sleep, faith, finances, notes, personal experiments, relationships, voice and
          extension activity are excluded. No search terms, alarm times, module choices, label details, filter values, timer values, blocked apps or content.</p>
        <p>Opt-in, offline loss, queue eviction and the 20,000-event daily service limit can leave gaps.
          Counts cannot establish unique users or prove non-use.</p>
      </section>
    <section>
      <h2>Nonfatal errors</h2>
      <p>Separately consented reports. No error rate can be inferred from usage counts.</p>
      {summary.errors.length > 0 ? <table>
        <thead><tr><th>Group</th><th>Days</th><th>Reports</th></tr></thead>
        <tbody>{summary.errors.map(error => <tr key={error.kind}>
          <th scope="row">{names[error.kind]}</th><td>{error.days}</td><td>{number(error.n)}</td>
        </tr>)}</tbody>
      </table> : <p className="empty">No error group meets the threshold. This does not rule out errors.</p>}
    </section>
    </div>
  </div>
}

export function Performance({ summary }: { summary: Summary }) {
  return <section className="performance" id="performance">
    <h2>Time to complete</h2>
    <p>Successful operations only. Median and P95 show the intervals reached by 50% and 95% of the measured operations. Only day planning, task saves, in-app calendar saves and manual sync are timed. No performance inference for other features.</p>
    {!summary.timings.length && <p className="empty">Too few eligible timings to estimate the distribution.</p>}
    {summary.timings.length > 0 && <>
      <div className="legend">{Object.entries(buckets).map(([key, text]) =>
        <span key={key}><i className={key} />{text}</span>)}</div>
      <div className="tableWrap" tabIndex={0} role="region" aria-label="Operation timings">
        <table>
          <thead><tr><th>Operation</th><th>Measured</th><th className="distribution">Duration distribution</th><th>Median</th><th>P95</th></tr></thead>
          <tbody>{summary.timings.map(timing => <tr key={timing.kind}>
            <th scope="row">{names[timing.kind]}</th><td data-label="Measured">{number(timing.n)}</td>
            <td className="distribution">
              <svg width="100%" height="14" role="img" aria-label={timing.bins.map((n, i) => Object.values(buckets)[i] + ' ' + n).join(', ')}>
                {timing.bins.map((n, i) => <rect key={i} className={Object.keys(buckets)[i]} height="14"
                  x={timing.bins.slice(0, i).reduce((a,b) => a+b, 0) / timing.n * 100 + '%'} width={n / timing.n * 100 + '%'}>
                  <title>{Object.values(buckets)[i]} · {number(n)}</title>
                </rect>)}
              </svg>
            </td>
            <td data-label="Median">{buckets[timing.median]}</td><td data-label="P95">{buckets[timing.p95]}</td>
          </tr>)}</tbody>
        </table>
      </div>
    </>}
  </section>
}

export function Comparison({ period, months, synthetic }: { synthetic: boolean; period: Period; months: Report['months'] }) {
  const signals = [...new Set(period.builds.flatMap(build => build.timings.map(item => item.kind)))]
  const [action, setAction] = useState('tabs_plan')
  const group = catalog.find(entry => entry.items.some(item => item.kind === action))!
  const [metric, setMetric] = useState('')
  const current = signals.includes(metric) ? metric : signals[0]
  return <section id="builds">
    <div className="sectionHeading">
      <h2>Build comparison</h2>
      <label>Feature
        <select value={action} onChange={event => setAction(event.target.value)}>
          {catalog.map(entry => <optgroup key={entry.key} label={entry.title}>
            {entry.items.map(item => <option key={item.kind} value={item.kind}>{item.label}</option>)}
          </optgroup>)}
        </select>
      </label>
      {signals.length > 0 && <label>Duration
        <select value={current} onChange={event => setMetric(event.target.value)}>
          {signals.map(key => <option value={key} key={key}>{names[key]}</option>)}
        </select>
      </label>}
    </div>
    <p>{group.title} · {units[group.items.find(item => item.kind === action)!.unit]}.
      Only released cells count. 0 is observed within a released group, — is missing or withheld.
      Action totals span different scopes in v1 and v2. Different release dates, participation and workload can change these results.</p>
    {period.builds.length ? <div className="tableWrap" tabIndex={0} role="region" aria-label="Build comparison">
      <table>
        <thead><tr><th>Version (build)</th><th>Feature</th><th>Actions</th><th>Planning</th><th>Acceptance</th><th>Cancellation</th><th>Median</th><th>P95</th></tr></thead>
        <tbody>{period.builds.map(build => {
          const time = build.timings.find(t => t.kind === current)
          return <tr key={label(build)}><th scope="row">{label(build)}<small>Usage schema {build.usageSchemas.join(', ') || '—'}</small></th>
            <td data-label="Feature">{value(count(build, group, synthetic, action))}</td>
            <td data-label="Actions">{build.actions ? number(build.actions) : '—'}</td>
            {rateNames.map(key => <td key={key} data-label={names[key]} title={specificRate(build.rates[key])}>{percent(build.rates[key])}
              <small>{build.rates[key] ? number(build.rates[key].num) + ' / ' + number(build.rates[key].den) : ''}</small>
            </td>)}
            <td data-label="Median">{time ? buckets[time.median] : '—'}
              {time && <small>n = {number(time.n)}</small>}
            </td>
            <td data-label="P95">{time ? buckets[time.p95] : '—'}</td>
          </tr>
        })}</tbody>
      </table>
    </div> : <p className="empty">There are no released build groups to compare.</p>}
    <details className="months">
      <summary>Closed months across builds</summary>
      {months.length ? <div className="tableWrap" tabIndex={0} role="region" aria-label="Monthly aggregates"><table>
        <thead><tr><th>Month</th><th>Actions</th><th>Planning</th><th>Acceptance</th><th>Cancellation</th></tr></thead>
        <tbody>{months.map(month => <tr key={month.month}><th scope="row">{date(month.month, true)}</th>
          <td data-label="Actions">{month.actions ? number(month.actions) : '—'}</td>
          {rateNames.map(key => <td key={key} data-label={names[key]}>{specificRate(month.rates[key])}</td>)}
        </tr>)}</tbody>
      </table></div> : <p>No closed month is available yet.</p>}
    </details>
  </section>
}

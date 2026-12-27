import { useState } from 'react'
import { buckets, date, label, names, number, percent, rateNames, specificRate } from './data.ts'
import type { Period, Report, Summary } from './data.ts'

const results: Record<string, string> = {
  generated: 'New proposals', empty: 'No new proposal', cancelled: 'Cancelled', failed: 'Failed',
  accepted: 'Applied', discarded: 'Discarded', saved: 'Saved', system_saved: 'Saved in system editor',
  completed: 'Completed',
}

export function Breakdown({ summary }: { summary: Summary }) {
  const sorted = [...summary.features].sort((a, b) => b.n - a.n)
  return <div className="breakdown" id="features">
    <section>
      <h2>Feature use</h2>
      <p>Open a row to see the outcomes for that action.</p>
      {!sorted.length && <p className="empty">No eligible usage counts.</p>}
      {sorted.map(({ key, n }) => <details className="feature" key={key}>
        <summary>
          <span>{names[key]}</span>
          <svg width="100%" height="8" aria-hidden="true">
            <rect rx="4" width="100%" height="8" className="rail" />
            <rect rx="4" width={n / sorted[0].n * 100 + '%'} height="8" />
          </svg>
          <strong>{number(n)}</strong>
        </summary>
        <dl>{Object.entries(summary.outcomes).filter(([name]) => name.startsWith(key + '_')).map(([name, count]) =>
          <div key={name}><dt>{results[name.slice(key.length + 1)]}</dt><dd>{number(count)}</dd></div>)}</dl>
      </details>)}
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
}

export function Performance({ summary }: { summary: Summary }) {
  return <section className="performance" id="performance">
    <h2>Time to complete</h2>
    <p>Successful operations only. Median and P95 show the intervals reached by 50% and 95% of the measured operations. The system calendar editor has no save timer.</p>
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

export function Comparison({ period, months }: { period: Period; months: Report['months'] }) {
  const signals = [...new Set(period.builds.flatMap(build => build.timings.map(item => item.kind)))]
  const [metric, setMetric] = useState('')
  const current = signals.includes(metric) ? metric : signals[0]
  return <section id="builds">
    <div className="sectionHeading">
      <h2>Build comparison</h2>
      {signals.length > 0 && <label>Duration
        <select value={current} onChange={event => setMetric(event.target.value)}>
          {signals.map(key => <option value={key} key={key}>{names[key]}</option>)}
        </select>
      </label>}
    </div>
    <p>All eligible builds in the selected window. Different release dates, participation and workload can change these results.</p>
    {period.builds.length ? <div className="tableWrap" tabIndex={0} role="region" aria-label="Build comparison">
      <table>
        <thead><tr><th>Version (build)</th><th>Actions</th><th>Planning</th><th>Acceptance</th><th>Cancellation</th><th>Median</th><th>P95</th></tr></thead>
        <tbody>{period.builds.map(build => {
          const time = build.timings.find(t => t.kind === current)
          return <tr key={label(build)}><th scope="row">{label(build)}</th><td data-label="Actions">{build.actions ? number(build.actions) : '—'}</td>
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

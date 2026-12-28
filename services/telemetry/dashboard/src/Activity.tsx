import { useState } from 'react'
import { date, names, number, percent, rateNames, series } from './data.ts'
import type { Period, Summary } from './data.ts'

const explanations = {
  planning: 'Runs with a new proposal / day and assisted planning attempts, including empty results, errors and cancellations.',
  adoption: 'Successful applications / successful applications plus explicit discards. A batch is one decision. Partial saves count as applied.',
  cancellation: 'Observed cancellations / planning, task, calendar and manual sync outcomes. Proposal decisions are excluded.',
}

export function Activity({ period, summary }: { period: Period; summary: Summary }) {
  const rows = series(period, summary)
  const [active, setActive] = useState<number | null>(null)
  const max = Math.max(1, ...rows.map(row => row.count ?? 0))
  const selected = rows[active ?? -1]
  const ticks = [0, 0.25, 0.5, 0.75, 1].map(position => rows[Math.round((rows.length - 1) * position)])
  return <section className="activity" aria-label="Activity and outcomes">
    <div className="plot">
      <div className="plotTitle">
        <h2>Recorded actions</h2>
        <span>By receipt day · UTC</span>
      </div>
      <div className="total">
        <strong>{summary.actions ? number(summary.actions) : '—'}</strong>
        <span aria-live="polite">{selected ? date(selected.day) + ' · ' +
          (selected.count === undefined ? 'No released count' : number(selected.count) + ' actions')
          : date(period.start) + ' – ' + date(period.end)}</span>
      </div>
      {summary.actions > 0 ? <>
        <div className="columns" role="group" aria-label="Daily activity">
          {rows.map((row, i) => <button key={row.day}
            aria-label={date(row.day) + (row.count ? ', ' + row.count + ' actions' : ', no released count')}
            aria-pressed={i === active} tabIndex={i === (active ?? 0) ? 0 : -1}
            onMouseEnter={() => setActive(i)} onFocus={() => setActive(i)}
            onClick={() => setActive(i)}
            onKeyDown={e => {
              if (e.key === 'Escape') setActive(null)
              if (e.key === 'Home' || e.key === 'End') {
                e.preventDefault()
                const group = e.currentTarget.parentElement
                const end = e.key === 'Home' ? group?.firstElementChild : group?.lastElementChild
                if (end instanceof HTMLButtonElement) end.focus()
              }
              if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') {
                const next = e.key === 'ArrowRight' ? e.currentTarget.nextElementSibling : e.currentTarget.previousElementSibling
                if (next instanceof HTMLButtonElement) next.focus()
              }
            }}>
            <svg width="100%" height="100%" aria-hidden="true">
              {row.count ? <rect width="100%" y={100 - row.count / max * 100 + '%'}
                  height={row.count / max * 100 + '%'} rx="3" />
                : <rect className="missing" width="100%" y="97%" height="3%" rx="2" />}
            </svg>
          </button>)}
        </div>
        <div className="axis">{ticks.map(row => <span key={row.day}>{date(row.day)}</span>)}</div>
        <p>Muted marks mean missing or withheld days. Select a bar for its count.</p>
      </> : <p className="noData">No usage group meets the release threshold for this selection.</p>}
    </div>
    <div className="rates">
      <h2>Outcomes</h2>
      {rateNames.map(key => {
        const rate = summary.rates[key]
        return <details key={key} className="rate">
          <summary>
            <span>{names[key]}<small>{rate ? number(rate.num) + ' of ' + number(rate.den) : 'Insufficient data'}</small></span>
            <strong>{percent(rate)}</strong>
          </summary>
          <p>{explanations[key]}</p>
        </details>
      })}
    </div>
  </section>
}

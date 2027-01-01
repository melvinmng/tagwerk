import { useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Download, LockKeyhole, RefreshCw, ShieldCheck, TriangleAlert } from 'lucide-react'
import { Activity } from './Activity.tsx'
import { Breakdown, Comparison, Performance } from './Breakdown.tsx'
import { draft, evidence, label, names } from './data.ts'
import type { Report } from './data.ts'
import logo from './icon.png'
import '@fontsource-variable/manrope'
import './style.css'

function download(text: string, key: string) {
  const blob = new Blob([text], { type: 'text/markdown;charset=utf-8' })
  const link = document.createElement('a')
  link.download = 'tagwerk-' + key + '.md'
  link.href = URL.createObjectURL(blob)
  link.click()
  setTimeout(() => URL.revokeObjectURL(link.href), 500)
}

function Review({ report }: { report: Report }) {
  return <section id="review">
    <h2>Review queue</h2>
    <p>Across builds, independent of filters. Weekly summaries appear from 50 actions.
      Repeated errors require 20 reports on at least two days. Build changes require {report.limits.comparison} observations
      per build and a change of 10 percentage points or two P95 intervals.</p>
    {!report.findings.length && <p className="empty">{report.services.includes('review')
      ? 'Waiting for an up-to-date review. The hourly check must complete before drafts are available.'
      : 'No review threshold was reached.'}</p>}
    {report.findings.map(item => {
      const { title, text } = evidence(item)
      const markdown = draft(item, report.through, report.synthetic)
      return <article key={item.id}>
        <div className="marker">{item.category === 'weekly' ? 'Weekly summary' : item.category === 'recurring' ? 'Repeated error' : 'Build change'}</div>
        <div>
          <h3>{title}</h3>
          <p>{text}</p>
          {item.category !== 'weekly' && <details>
            <summary>Review GitHub issue draft</summary>
            <pre>{markdown}</pre>
            <button type="button" className="download" onClick={() => download(markdown, item.id)}>
              <Download size={16}/> Save Markdown draft
            </button>
            <p>This file stays on this device. Nothing is sent to GitHub.</p>
          </details>}
        </div>
      </article>
    })}
  </section>
}

function Notes({ report }: { report: Report }) {
  return <details className="notes">
    <summary><ShieldCheck size={18}/> How the numbers are counted</summary>
    <div>
      <p>Only completed UTC receipt days appear. Offline delivery can shift activity to a later day.
        Counts describe opt-in actions. They cannot establish audience size, retention or individual behaviour.</p>
      <p>Each observed outcome needs at least {report.limits.sessions} different sessions per day and build.
        If any outcome is too rare, all results for that feature, day and build are withheld. One person can have many sessions.
        A dash means no released value.</p>
      <p>Rates use at least {report.limits.rate} observed outcomes. Open each outcome for the denominator.
        A closed app, missing event or connection failure does not count as a cancellation.</p>
      <p>Timing estimates require {report.limits.timing} successful operations. Only days with at least {report.limits.sessions} sessions per occupied
        interval contribute. The median and P95 use the first interval reaching 50% and 95% of those measurements.
        Diagnostic timings are excluded.</p>
      <p>Technical errors have a separate permission. Error reports and usage events cannot be matched.
        Crash reports remain in Apple’s diagnostic tools.</p>
    </div>
  </details>
}

function Insights({ report }: { report: Report }) {
  const [range, setRange] = useState('28')
  const [build, setBuild] = useState('')
  const period = report.windows[range]
  const selected = period.builds.find(row => label(row) === build)
  const summary = selected ?? period.summary
  return <>
    <div className="filters">
      <div role="group" aria-label="Reporting window">
        {['7','28','84'].map(value => <button key={value} aria-pressed={range === value}
          onClick={() => { setRange(value); setBuild('') }}>{value} days</button>)}
      </div>
      <label>Build
        <select value={selected ? build : ''} onChange={event => setBuild(event.target.value)}>
          <option value="">All builds</option>
          {period.builds.map(row => <option key={label(row)}>{label(row)}</option>)}
        </select>
      </label>
    </div>
    <Activity period={period} summary={summary} key={range + build}/>
    <Notes report={report}/>
    <Breakdown summary={summary} synthetic={report.synthetic}/>
    <Performance summary={summary}/>
    <Comparison synthetic={report.synthetic} period={period} months={report.months}/>
    <Review report={report}/>
  </>
}

function Dashboard() {
  const [report, setReport] = useState<Report>()
  const [failed, setFailed] = useState(false)
  const [revision, setRevision] = useState(0)
  const refresh = () => { setFailed(false); setReport(undefined); setRevision(value => value + 1) }

  useEffect(() => {
    const controller = new AbortController()
    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(12000)])
    fetch('/api/report', { signal, cache: 'no-store', credentials: 'same-origin', redirect: 'error' })
      .then(async response => {
        if (!response.ok) throw new Error('Report unavailable')
        const payload: Report = await response.json()
        if (!controller.signal.aborted) setReport(payload)
      }).catch(() => { if (!controller.signal.aborted) setFailed(true) })
    return () => controller.abort()
  }, [revision])

  return <>
    <header>
      <div className="bar">
        <a className="brand" href="#overview"><img src={logo} alt="" width="34" height="34"/> Tagwerk</a>
        {report?.state === 'ready' && <nav aria-label="Dashboard">
          <a href="#features">Activity</a><a href="#performance">Performance</a>
          <a href="#builds">Builds</a><a href="#review">Review</a>
        </nav>}
        <span className="private"><LockKeyhole size={15}/> Private</span>
      </div>
    </header>
    <main id="overview">
      <div className="heading">
        <div>
          <h1>Product insights</h1>
          {report && <p>{report.synthetic && <span className="test">Synthetic data</span>} Through {report.through} UTC</p>}
        </div>
        <button className="refresh" type="button" onClick={refresh} aria-label="Refresh report"><RefreshCw size={17}/></button>
      </div>
      {failed && <div className="notice" role="alert">Report unavailable. Check the private connection and service health, then refresh.</div>}
      {!report && !failed && <p role="status">Loading closed periods…</p>}
      {report && <>
        {!report.services.length && <p role="status">No active service alerts for intake, reporting or the gateway.</p>}
        {!!report.services.length && <div className="notice" role="alert"><TriangleAlert size={18}/>
          Service check failed. {report.services.map(key => names[key]).join(', ')}
        </div>}
        {report.state === 'ready' ? <Insights report={report}/> :
          <section className="hold">
            <ShieldCheck size={32}/>
            <h2>{report.state === 'held' ? 'No build is enabled for reporting' : 'The retention check is overdue'}</h2>
            <p>{report.state === 'held'
              ? 'Only builds approved for the current consent policy qualify. Earlier reports remain excluded.'
              : 'No figures are shown until the cleanup job has completed successfully. Check the maintenance service.'}</p>
          </section>}
      </>}
    </main>
    <footer>Tagwerk · Private aggregate report · <a href="/NOTICE.txt" download="NOTICE.txt">Licences</a></footer>
  </>
}

createRoot(document.getElementById('root')!).render(<Dashboard/>)

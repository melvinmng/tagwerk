import test from 'node:test'
import { catalog, count } from '../src/catalog.ts'
import assert from 'node:assert/strict'
import { draft, evidence, percent, series } from '../src/data.ts'
import type { Finding, Period, Summary } from '../src/data.ts'

test('UTC windows preserve gaps and both endpoints over a leap year', () => {
  const period = {start:'2024-02-28', end:'2024-03-01'} as Period
  const summary = {activity:[{date:'2024-02-29', n:33}]} as Summary
  assert.deepEqual(series(period, summary), [
    {day:'2024-02-28', count:undefined}, {day:'2024-02-29', count:33}, {day:'2024-03-01', count:undefined},
  ])
})

test('zero is different from a withheld value', () => {
  assert.equal(percent({num:0,den:50}),'0.0%')
  assert.equal(percent(null),'—')
})

test('a draft is reproducible and contains only released evidence', () => {
  const item: Finding = {id:'2026-12-21-recurring-task_write',category:'recurring',signal:'task_write',
    evidence:{days:3,n:40}}
  assert.match(evidence(item).text,/40 reports across 3/)
  const text = draft(item,'2026-12-26',true)
  assert.ok(text.includes('[Synthetic test]') && text.includes(item.id))
  assert.equal(text,draft(item,'2026-12-26',true))
  assert.doesNotMatch(text,/https?:|@|[0-9a-f]{8}-[0-9a-f]{4}/i)
})

test('only a released sibling allows an observed zero, with independent build coverage', () => {
  const focus = catalog.find(group => group.key === 'focus')!
  const calendar = catalog.find(group => group.key === 'calendar')!
  const missing = { usageSchemas: [1], features: [], outcomes: {} } as unknown as Summary
  assert.equal(count(missing, focus, false), 'Outside scope')
  assert.equal(count(missing, calendar, false), 'Outside scope')
  assert.equal(count(missing, calendar, true), '—')
  assert.equal(count({ ...missing, usageSchemas: [] }, focus, false), '—')
  const current = { ...missing, usageSchemas: [2] }
  assert.equal(count(current, focus, false, 'focus_pause'), '—')
  const released = { ...current, features: [{ key: 'focus', n: 12 }], outcomes: { focus_start: 12 } }
  assert.equal(count(released, focus, false, 'focus_pause'), 0)
  assert.equal(count(released, focus, false, 'focus_start'), 12)
})

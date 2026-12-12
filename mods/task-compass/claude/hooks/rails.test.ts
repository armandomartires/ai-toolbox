import { expect, test } from 'claude-code/testing'

import { parseSprints } from './model'
import { carousel, columnRows, daysLeft, focusOf, isLate, progressBar } from './rails'
import type { ColumnContext } from './rails'

const GOALS = `## Sprint 1 — Setup
Dates: 2026-10-19 → 2026-10-26
- [x] One
- [x] Two
- [x] Three
- [x] Four
- [>] Five
  The one being worked on

## Sprint 2 — Next
Dates: 2026-10-27 → 2026-11-06
- [x] Done one
- [ ] Open one
`

const DAY = 86_400_000
const at = (date: string) => Date.parse(date) + 9 * 3_600_000

const context = (over: Partial<ColumnContext> = {}): ColumnContext => ({
  isCurrent: true,
  focusId: undefined,
  isGuess: false,
  declared: null,
  tasks: [],
  room: 40,
  inner: 20,
  nowMs: 0,
  ...over,
})

test('a sprint shows its progress and whether it ran past its end', () => {
  const [setup, next] = parseSprints(GOALS)
  expect(progressBar(setup!)).toBe('▰▰▰▰▱ 4/5')
  expect(progressBar(next!)).toBe('▰▰▰▱▱ 1/2')
  expect(daysLeft(next!, at('2026-11-04'))).toBe(2)
  expect(daysLeft(next!, at('2026-11-06'))).toBe(0)
  expect(daysLeft(next!, at('2026-11-09'))).toBe(-3)
  expect(daysLeft(next!, 0)).toBeUndefined()
  expect(isLate(setup!, at('2026-10-28'))).toBe(true)
  expect(isLate(next!, at('2026-10-28'))).toBe(false)

  // The progress line under the sprint's dot, red and marked once late.
  const late = columnRows(setup!, context({ nowMs: at('2026-10-28') }))[1]
  expect(late?.text).toBe('▰▰▰▰▱ 4/5 LATE')
  expect(late?.textColor).toBe('red')
  expect(columnRows(next!, context({ nowMs: at('2026-10-28') }))[1]?.text).toBe('▰▰▰▱▱ 1/2')
  // The sprint's card says how long is left.
  const card = columnRows(next!, context({ nowMs: at('2026-11-04') }))[0]?.card
  expect(card?.lines.map(line => line.text)).toContain('2 days left')
})

test("a story in its own sprint's column drops the sprint's S###. prefix; the open card keeps the full title", () => {
  const [post, named] = parseSprints(`## S019 — Post
- [x] S019.T001 — First
- [>] S019.T002 — Second
- [ ] S018.T009 — Carried
- [ ] B-057 Item
- [ ] S19.T003 — Short label

## Sprint 20 — Next
- [ ] S020.T001 — Named by its heading
- [ ] S002.T001 — Its place, not its name
`)
  expect(columnRows(named!, context()).map(row => row.text)).toEqual(expect.arrayContaining(['T001 — Named by its heading', 'S002.T001 — Its place, not its name']))
  const rows = columnRows(post!, context({ room: 40, inner: 40 }))
  const texts = rows.map(row => row.text)
  expect(texts).toContain('T001 — First')
  expect(texts).toContain('T002 — Second')
  expect(texts).toContain('T003 — Short label')
  expect(texts).toContain('S018.T009 — Carried')
  expect(texts).toContain('B-057 Item')
  expect(rows.find(row => row.text === 'T002 — Second')?.card?.lines[0]?.text).toBe('S019.T002 — Second')
})

test('a long column folds its leading done stories; an open card, drawn under the columns, changes none', () => {
  const [setup] = parseSprints(GOALS)
  const texts = (ctx: ColumnContext) => columnRows(setup!, ctx).map(row => row.text)
  // 13 rows: the dot, its progress, its toggle and five stories spaced by rails. Nothing folds.
  const closed = texts(context({ room: 13 }))
  expect(closed).toContain('One')
  expect(closed.filter(text => text === '')).toHaveLength(5)
  // Less room folds the leading done stories into one dot.
  const tight = texts(context({ room: 8 }))
  expect(tight).not.toContain('One')
  expect(tight).toContain('4 stories done')
})

test('a sprint\'s fold toggle hangs under its progress line, counts the rows it hides when folded, and a sprint with no stories has none', () => {
  const [setup] = parseSprints(GOALS)
  const open = columnRows(setup!, context())
  // Header, progress, then the toggle on the rail, the rail's run, and the stories.
  expect(open.slice(0, 3).map(row => row.text)).toEqual(['S1 Setup', '▰▰▰▰▱ 4/5', '▾ HIDE'])
  expect(open[2]).toMatchObject({ prefix: '│ ', color: 'line-strong', fold: { n: 1, isFolded: false } })
  expect(open.map(row => row.text)).toContain('One')
  // Folded: only those three rows, and the count of the story rows hidden.
  const folded = columnRows(setup!, context({ isFolded: true }))
  expect(folded.map(row => row.text)).toEqual(['S1 Setup', '▰▰▰▰▱ 4/5', '▸ SHOW 5'])
  expect(folded[2]?.fold).toEqual({ n: 1, isFolded: true, hidden: 5 })
  expect(columnRows({ ...setup!, stories: [] }, context()).some(row => row.fold)).toBe(false)
})

test('the carousel centres the current sprint until scrolled, within the ends', () => {
  expect(carousel(72, 5, 2, null)).toMatchObject({ count: 3, first: 1, centred: 1, later: 1, columnWidth: 24, cardWidth: 72, inner: 68 })
  expect(carousel(72, 5, 2, 0)).toMatchObject({ first: 0, later: 2 })
  expect(carousel(72, 5, 2, 9)).toMatchObject({ first: 2, later: 0 })
  expect(carousel(44, 3, 0, null)).toMatchObject({ count: 2, first: 0 })
})

test('the story worked on is the named one, else the one in progress', () => {
  const sprints = parseSprints(GOALS)
  expect(focusOf(sprints, null, [])).toMatchObject({ cur: 0, focusId: '1.5', isGuess: false })
  expect(focusOf(sprints, { story: '2.2' }, [])).toMatchObject({ focusId: '2.2' })
  // A finished story named earlier gives way to the one in progress.
  expect(focusOf(sprints, { story: '2.1' }, []).focusId).toBe('1.5')
})

test('days count from the clock day, not the hour', () => {
  const [, next] = parseSprints(GOALS)
  expect(daysLeft(next!, Date.parse('2026-11-05') + DAY - 1)).toBe(1)
})

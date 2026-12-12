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
  expect(columnRows(named!, context()).map(row => row.text)).toEqual(expect.arrayContaining(['T001 Named by its heading', 'S002.T001 — Its place, not its name']))
  const rows = columnRows(post!, context({ room: 40, inner: 40 }))
  const texts = rows.map(row => row.text)
  expect(texts).toContain('T001 First')
  expect(texts).toContain('T002 Second')
  expect(texts).toContain('T003 Short label')
  expect(texts).toContain('S018.T009 — Carried')
  expect(texts).toContain('B-057 Item')
  expect(rows.find(row => row.text === 'T002 Second')?.card?.lines[0]?.text).toBe('S019.T002 — Second')
})

test('a long column folds its leading done stories; an open card, drawn under the columns, changes none', () => {
  const [setup] = parseSprints(GOALS)
  const texts = (ctx: ColumnContext) => columnRows(setup!, ctx).map(row => row.text)
  // 14 rows: the dot, its progress, its dates, its toggle and five stories spaced by rails. Nothing folds.
  const closed = texts(context({ room: 14 }))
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
  expect(open.slice(0, 4).map(row => row.text)).toEqual(['S1 Setup', '▰▰▰▰▱ 4/5', '10-19 → 10-26', '▾ HIDE'])
  expect(open[3]).toMatchObject({ prefix: '│ ', color: 'line-strong', fold: { n: 1, isFolded: false } })
  expect(open.map(row => row.text)).toContain('One')
  // Folded: only those three rows, and the count of the story rows hidden.
  const folded = columnRows(setup!, context({ isFolded: true }))
  expect(folded.map(row => row.text)).toEqual(['S1 Setup', '▰▰▰▰▱ 4/5', '10-19 → 10-26', '▸ SHOW 5'])
  expect(folded[3]?.fold).toEqual({ n: 1, isFolded: true, hidden: 5 })
  expect(columnRows({ ...setup!, stories: [] }, context()).some(row => row.fold)).toBe(false)
})

test('the carousel centres the current sprint until scrolled, within the ends', () => {
  expect(carousel(72, 5, 2, null)).toMatchObject({ count: 3, first: 1, centred: 1, later: 1, columnWidth: 24, cardWidth: 72, inner: 68 })
  expect(carousel(72, 5, 2, 0)).toMatchObject({ first: 0, later: 2 })
  expect(carousel(72, 5, 2, 9)).toMatchObject({ first: 2, later: 0 })
  expect(carousel(44, 3, 0, null)).toMatchObject({ count: 2, first: 0 })
})

test('the carousel shows at most three columns, at any width (S019.T028)', () => {
  for (const cols of [22, 44, 66, 88, 132, 200, 400]) {
    expect(carousel(cols, 9, 4, null).count, `${cols} cols`).toBeLessThanOrEqual(3)
  }
  expect(carousel(200, 9, 4, null)).toMatchObject({ count: 3, first: 3, later: 3, columnWidth: 66 })
  expect(carousel(200, 2, 0, null).count).toBe(2)
})

test('a sprint\'s dates sit under its progress line, dim: month-day in one year, year-month-day across two, a start alone while open, none without a start (S019.T028)', () => {
  const rows = (dates: string) => {
    const [sprint] = parseSprints(`## One\n${dates ? `Dates: ${dates}\n` : ''}- [ ] A\n`)
    return columnRows(sprint!, context())
  }
  const done = rows('2026-11-02 → 2026-11-13')
  expect(done.slice(0, 3).map(row => row.text)).toEqual(['S1 One', '▱▱▱▱▱ 0/1', '11-02 → 11-13'])
  expect(done[2]).toMatchObject({ prefix: '│ ', glyph: '', dim: true })
  expect(rows('2026-11-02 →')[2]?.text).toBe('11-02 →')
  expect(rows('2026-11-02 → (open)')[2]?.text).toBe('11-02 →')
  expect(rows('2026-11-02 ->')[2]?.text).toBe('11-02 →')
  // Across two years the arrow takes no spaces, so the row fits a 22-cell column's 17 (S019.T028).
  expect(rows('2026-12-28 → 2027-01-08')[2]?.text).toBe('26-12-28→27-01-08')
  expect(rows('2026-12-28 → 2027-01-08')[2]?.text.length).toBeLessThanOrEqual(17)
  // The pane reads a date as sprintEnd does: a lone date is a one-day sprint, `to` joins a start and an end.
  expect(rows('2026-10-18')[2]?.text).toBe('10-18 → 10-18')
  expect(rows('2026-10-19 to 2026-10-26')[2]?.text).toBe('10-19 → 10-26')
  expect(rows('2026-10-19 – (open)')[2]?.text).toBe('10-19 →')
  expect(rows('2026-10-14 — extended')[2]?.text).toBe('10-14 → 10-14')
  // No start date: no row; the toggle follows the progress line.
  expect(rows('').slice(0, 3).map(row => row.text)).toEqual(['S1 One', '▱▱▱▱▱ 0/1', '▾ HIDE'])
  expect(rows('sometime in autumn').map(row => row.text)).not.toContain('sometime in autumn')
  // The row counts toward the column's height: the same room folds a dated column sooner than an undated one.
  const [dated] = parseSprints('## One\nDates: 2026-11-02 →\n- [x] A\n- [x] B\n- [ ] C\n')
  const [bare] = parseSprints('## One\n- [x] A\n- [x] B\n- [ ] C\n')
  const room = 7
  expect(columnRows(bare!, context({ room })).map(row => row.text)).toContain('A')
  expect(columnRows(dated!, context({ room })).map(row => row.text)).not.toContain('A')
  // A folded sprint still shows it.
  expect(columnRows(dated!, context({ isFolded: true })).map(row => row.text)).toEqual(['S1 One', '▰▰▰▱▱ 2/3', '11-02 →', '▸ SHOW 3'])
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

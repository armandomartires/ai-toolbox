import { expect, test } from 'claude-code/testing'

import { BRIEFS, ROADMAP } from './fixtures/sigma'
import {
  briefName,
  datesOf,
  layoutOf,
  parseRoadmap,
  planSprints,
  rawStatus,
  readRoadmap,
  roadmapNote,
  spaced,
  statusOfRaw,
  taskIdOf,
} from './plan'
import { boardTitle, carousel, columnRows, focusOf, isLate, sprintEnd } from './rails'
import type { ColumnContext } from './rails'

const TASKS = '/q/.ai/tasks'
const briefs = Object.entries(BRIEFS).map(([file, text]) => ({ file, text }))
const board = () => planSprints(parseRoadmap(ROADMAP), briefs, TASKS)
const at = (date: string) => Date.parse(date) + 9 * 3_600_000

const context = (over: Partial<ColumnContext> = {}): ColumnContext => ({
  isCurrent: true,
  focusId: undefined,
  isGuess: false,
  declared: null,
  tasks: [],
  room: 60,
  opened: null,
  inner: 30,
  nowMs: 0,
  ...over,
})

test('the roadmap rows are the sprints, in number order, with their own labels', () => {
  const rows = parseRoadmap(ROADMAP)
  // Every row of the real Sprint history; S083 never existed.
  expect(rows).toHaveLength(88)
  expect(rows.some(row => row.n === 83)).toBe(false)
  // `(open)` counts only in the Dates cell: S005 has it in Commits.
  expect(rows.filter(row => row.isMarkedOpen).map(row => row.n)).toEqual([43, 66, 76, 87, 88, 89])
  const sprints = board()
  expect(sprints.find(one => one.n === 87)).toMatchObject({
    label: 'S087',
    title: 'Net Box Network Model',
    dates: '2026-10-19 →',
  })
  // A theme that only points to a review is no goal.
  expect(sprints.find(one => one.n === 2)?.goal).toBe('')
})

test('open sprints are marked open and have a task not done, and sit together last', () => {
  const sprints = board()
  // S043 is marked open but done; S082 and S001 have tasks not done but are not marked.
  expect(sprints.filter(one => one.isOpen).map(one => one.label)).toEqual(['S087', 'S088', 'S089'])
  expect(sprints.slice(-3).map(one => one.label)).toEqual(['S087', 'S088', 'S089'])
  expect(sprints.find(one => one.n === 43)?.isOpen).toBe(false)
  expect(sprints.find(one => one.n === 82)?.isOpen).toBe(false)
  // The pane centres the middle one, and its caption names them all.
  const { cur } = focusOf(sprints, null, [])
  expect(sprints[cur]?.label).toBe('S088')
  expect(boardTitle(sprints, cur)).toBe('S087–S089 open · 88 sprints')
  // Open sprints apart are listed, not written as a range.
  const apart = sprints.map(one => ({ ...one, isOpen: one.n === 1 || one.n === 89 }))
  expect(boardTitle(apart, cur)).toBe('S001, S089 open · 88 sprints')
  const view = carousel(72, sprints.length, cur, null)
  expect(sprints.slice(view.first, view.first + view.count).map(one => one.label)).toEqual(['S087', 'S088', 'S089'])
  // Centred on the open group even when no open sprint is under way: without
  // S088's done task, the first sprint not done would be S001.
  const quiet = planSprints(
    parseRoadmap(ROADMAP),
    briefs.filter(one => !one.file.startsWith('S088_ProjectVault.T001')),
    TASKS,
  )
  expect(quiet[focusOf(quiet, null, []).cur]?.label).toBe('S088')
})

test('each brief is a story with its own id, its status read from its first words', () => {
  const s087 = board().find(one => one.n === 87)
  expect(s087?.stories.map(story => [story.id, story.status])).toEqual([
    ['S087.T001', 'done'],
    ['S087.T002', 'done'],
    ['S087.T003', 'done'],
    ['S087.T004', 'todo'],
    ['S087.T005', 'todo'],
    ['S087.T006', 'todo'],
    ['S087.T007', 'todo'],
    ['S087.T008', 'blocked'],
  ])
  const t001 = s087?.stories[0]
  expect(t001?.title).toBe('Adr Network Model')
  expect(t001?.details).toEqual([
    'Status: done (2026-10-20), pending the closing MR',
    `${TASKS}/S087_NetBoxNetworkModel.T001_AdrNetworkModel.md`,
  ])
  // The status's own line, where Claude edits it (0-based).
  expect(t001?.line).toBe(2)
  // closed, resolved and complete are done; the change record and the template are no story.
  const s002 = board().find(one => one.n === 2)
  expect(s002?.stories).toHaveLength(8)
  expect(s002?.stories.every(story => story.status === 'done')).toBe(true)
  expect(board().find(one => one.n === 43)?.stories.map(story => story.id)).toEqual([
    'S043.T001',
    'S043.T002',
    'S043.T003',
    'S043.T004',
    'S043.T005',
    'S043.T006',
  ])
})

test('a status the pane does not know stays visible, counted on its sprint', () => {
  const odd = { file: 'S087_NetBoxNetworkModel.T009_Odd.md', text: '# S087.T009\n\n**Status**: parked for now\n' }
  const none = { file: 'S087_NetBoxNetworkModel.T010_Bare.md', text: '# S087.T010\n\nNo status line.\n' }
  const s087 = planSprints(parseRoadmap(ROADMAP), [...briefs, odd, none], TASKS).find(one => one.n === 87)
  expect(s087?.unknown).toBe(2)
  const t009 = s087?.stories.find(story => story.id === 'S087.T009')
  expect(t009?.status).toBe('todo')
  expect(t009?.details[0]).toBe('Status: "parked for now" is not a status the pane knows; shown as To do')
  const card = columnRows(s087!, context())[0]?.card?.lines.map(line => line.text).join(' ')
  expect(card).toContain('2 with a status the pane does not know')
  // A board with nothing unknown says nothing about it.
  const plain = columnRows(board().find(one => one.n === 88)!, context())[0]?.card?.lines.map(line => line.text)
  expect(plain?.some(line => line.includes('does not know'))).toBe(false)
})

test('statuses as people write them map onto the pane\'s six', () => {
  const of = (raw: string) => statusOfRaw(raw)
  expect(of('done (2026-10-15), pending the merge request')).toEqual({ status: 'done', known: true })
  expect(of('resolved 2026-09-09 (S002.T008) — confirmed')).toEqual({ status: 'done', known: true })
  expect(of('closed — superseded by T004')).toEqual({ status: 'done', known: true })
  expect(of('cancelled')).toEqual({ status: 'done', known: true })
  expect(of('not started')).toEqual({ status: 'todo', known: true })
  expect(of('in progress')).toEqual({ status: 'in_progress', known: true })
  expect(of('blocked until 2026-10-30')).toEqual({ status: 'blocked', known: true })
  expect(of('')).toEqual({ status: 'todo', known: false })
  // The first **Status** line within the first 20, its markup stripped.
  expect(rawStatus('# T\n\n**Status**: **complete** — verified\n')).toEqual({ raw: 'complete — verified', line: 2 })
  expect(rawStatus(`${'\n'.repeat(20)}**Status**: done\n`)).toBeUndefined()
})

test('dates read as the pane writes them; a sprint with no end is never late', () => {
  expect(datesOf('2026-10-19 – (open)')).toBe('2026-10-19 →')
  expect(datesOf('2026-09-04 –')).toBe('2026-09-04 →')
  expect(datesOf('2026-09-05 – 2026-09-09')).toBe('2026-09-05 → 2026-09-09')
  expect(datesOf('2026-10-18')).toBe('2026-10-18')
  const s087 = board().find(one => one.n === 87)!
  expect(sprintEnd(s087)).toBeUndefined()
  expect(isLate(s087, at('2026-12-31'))).toBe(false)
  expect(columnRows(s087, context({ nowMs: at('2026-12-31') }))[1]?.text).not.toContain('late')
  // GOALS.md's own forms keep their end: after the arrow, else the last date.
  const goals = (dates: string) => ({ n: 1, title: 'S', goal: '', dates, status: 'todo' as const, stories: [] })
  expect(sprintEnd(goals('2026-10-19 → 2026-10-26'))).toBe('2026-10-26')
  expect(sprintEnd(goals('2026-10-19 to 2026-10-26'))).toBe('2026-10-26')
  expect(sprintEnd(goals('2026-10-18'))).toBe('2026-10-18')
  expect(sprintEnd(goals('2026-10-14 — extended'))).toBe('2026-10-14')
  expect(sprintEnd(goals('2026-10-19 – (open)'))).toBeUndefined()
})

test('the layout declaration, brief names, task ids and titles', () => {
  expect(layoutOf(undefined)).toEqual({ root: '.ai', entrypoint: '00.CONVENTIONS.md' })
  expect(layoutOf('{ "root": ".ai/workflow/", "entrypoint": "AGENTS.md" }')).toEqual({ root: '.ai/workflow', entrypoint: 'AGENTS.md' })
  expect(layoutOf('{ "root": ".ai", "tracker": "files" }')).toEqual({ error: '.ai-layout.json has an unknown key: tracker' })
  expect(layoutOf('{ "root": "/abs" }')).toEqual({ error: '.ai-layout.json root must be relative' })
  expect(layoutOf('{ "root": "./.ai/" }')).toEqual({ root: '.ai', entrypoint: '00.CONVENTIONS.md' })
  expect('error' in layoutOf('{ nope')).toBe(true)

  expect(briefName('S087_NetBoxNetworkModel.T004_SiteToSiteTunnel.md')).toEqual({ sprint: 87, task: 4, name: 'SiteToSiteTunnel' })
  expect(briefName('S012.T003_WorkedExample.md')).toEqual({ sprint: 12, task: 3, name: 'WorkedExample' })
  expect(briefName('S043_IntranetWebHost.T001.change-record.md')).toBeUndefined()
  expect(briefName('0000_TEMPLATE.md')).toBeUndefined()

  expect(['S087.T004', 's87.t4', '87.4', ' S087.T004 '].map(taskIdOf)).toEqual(['S087.T004', 'S087.T004', 'S087.T004', 'S087.T004'])
  expect(taskIdOf('nope')).toBe('nope')
  expect(spaced('FixPVECluster')).toBe('Fix PVE Cluster')
  expect(spaced('ThirdSitePt2')).toBe('Third Site Pt2')
})

test('on a .ai/ board the work is looked for in every open sprint', () => {
  const sprints = board()
  const live = [{ id: '1', text: 'Draw the site to site tunnel', status: 'in_progress' as const }]
  expect(focusOf(sprints, null, live)).toMatchObject({ focusId: 'S087.T004', isGuess: true })
  expect(focusOf(sprints, { story: 'S089.T001' }, [])).toMatchObject({ focusId: 'S089.T001', isGuess: false })
  // The open sprints' columns are named by their labels.
  expect(columnRows(sprints.at(-1)!, context())[0]?.text).toBe('S089 Owner Step Tiers')
})

const table = (...rows: string[]) =>
  `# Roadmap\n\n## Sprint history\n\n| Sprint | Dates | Commits | Theme |\n|---|---|---|---|\n${rows.join('\n')}\n\n## Next\n`

test('a roadmap row reads as `S002_Name`, `S002` Name or S002 Name, the title from the text', () => {
  const rows = parseRoadmap(
    table(
      '| `S001_Base_Work` | 2026-11-01 | — | a |',
      '| `S002` Generic project | 2026-11-02 | — | b |',
      '| S003 Plain text name | 2026-11-03 | — | c |',
      '| S004_Bare | 2026-11-04 | — | d |',
    ),
  )
  expect(rows.map(row => [row.n, row.name])).toEqual([
    [1, 'Base_Work'],
    [2, 'Generic project'],
    [3, 'Plain text name'],
    [4, 'Bare'],
  ])
  const sprints = planSprints(rows, [], TASKS)
  expect(sprints.map(one => one.title)).toEqual(['Base Work', 'Generic project', 'Plain text name', 'Bare'])
})

test('a table of only unreadable rows is told apart from an empty one, with the count', () => {
  const unreadable = readRoadmap(table('| Generic | 2026-11-01 | — | a |', '| S002 | x | — | b |', '| `T3` Name | | | |', '| 4 | | | |'))
  expect(unreadable).toMatchObject({ found: 4, skipped: 4 })
  expect(unreadable.rows).toEqual([])
  expect(roadmapNote(unreadable)).toBe(
    '4 rows under Sprint history, none starts with S### and a name (expected `S001_Name` or `S001` Name)',
  )
  // An empty table, and a roadmap with no section, hold no rows to count.
  expect(roadmapNote(readRoadmap(table()))).toBe('')
  expect(roadmapNote(readRoadmap('# Roadmap\n'))).toBe('')
})

test('a mixed table says how many rows were skipped', () => {
  const mixed = readRoadmap(table('| `S001_Base` | 2026-11-01 | — | a |', '| Generic | | | |', '| `S002` Next one | | | |', '| — | | | |'))
  expect(mixed.rows.map(row => row.n)).toEqual([1, 2])
  expect(mixed).toMatchObject({ found: 4, skipped: 2 })
  expect(roadmapNote(mixed)).toBe(
    '2 rows under Sprint history skipped, not starting with S### and a name (expected `S001_Name` or `S001` Name)',
  )
  expect(roadmapNote(readRoadmap(table('| `S001_Base` | | | |', '| Generic | | | |')))).toMatch(/^1 row under/)
})

test('briefs whose sprint has no roadmap row make a derived sprint, marked missing', () => {
  const rows = parseRoadmap(table('| `S001_Base` | 2026-11-01 – 2026-11-02 | — | a |'))
  const sprints = planSprints(
    rows,
    [
      { file: 'S001.T001_Done.md', text: '# T\n**Status**: done\n' },
      { file: 'S007.T001_Name.md', text: '# T\n**Status**: in progress\n' },
      { file: 'S007.T002_Other.md', text: '# T\n**Status**: done\n' },
    ],
    TASKS,
  )
  expect(sprints.map(one => one.label)).toEqual(['S001', 'S007'])
  expect(sprints[1]).toMatchObject({
    n: 7,
    title: '',
    dates: '',
    goal: "missing from the roadmap's Sprint history",
    isOpen: true,
  })
  expect(sprints[1]?.stories.map(story => story.id)).toEqual(['S007.T001', 'S007.T002'])
  // With no roadmap rows at all, the briefs still show.
  expect(planSprints([], [{ file: 'S007.T001_Name.md', text: '# T\n**Status**: todo\n' }], TASKS)).toHaveLength(1)
})

test('with no `(open)` row, a sprint with an unfinished brief and no end date is open; `(open)` keeps its say', () => {
  const todo = { file: 'S001.T001_A.md', text: '# T\n**Status**: todo\n' }
  const todo2 = { file: 'S002.T001_A.md', text: '# T\n**Status**: todo\n' }
  const done3 = { file: 'S003.T001_A.md', text: '# T\n**Status**: done\n' }
  const todo4 = { file: 'S004.T001_A.md', text: '# T\n**Status**: todo\n' }
  const rowsOf = (...r: string[]) => parseRoadmap(table(...r))
  const unmarked = planSprints(
    rowsOf(
      '| `S001` One | 2026-11-01 – | — | |',
      '| `S002` Two | 2026-11-02 – 2026-11-03 | — | |',
      '| `S003` Three | 2026-11-04 – | — | |',
      '| `S004` Four | | — | |',
    ),
    [todo, todo2, done3, todo4],
    TASKS,
  )
  // S002 ended; S003 has nothing left to do.
  expect(unmarked.filter(one => one.isOpen).map(one => one.label)).toEqual(['S001', 'S004'])
  // One row says (open): only it counts, as before.
  const marked = planSprints(
    rowsOf('| `S001` One | 2026-11-01 – | — | |', '| `S002` Two | 2026-11-02 – (open) | — | |'),
    [todo, todo2],
    TASKS,
  )
  expect(marked.filter(one => one.isOpen).map(one => one.label)).toEqual(['S002'])
})

test('a free-text sprint name is kept verbatim, minus a leading separator; an identifier is still spaced', () => {
  const sprints = planSprints(
    parseRoadmap(
      table('| `S002` iOS app | | — | |', '| `S003` GitLab CI_runner | | — | |', '| S004 — Dashed name | | | |', '| S005: Colon name | | | |', '| `S006_NetBoxModel` | | | |'),
    ),
    [],
    TASKS,
  )
  expect(sprints.map(one => one.title)).toEqual(['iOS app', 'GitLab CI_runner', 'Dashed name', 'Colon name', 'Net Box Model'])
  // A separator and nothing after it is no name.
  expect(parseRoadmap(table('| S007 — | | | |'))).toEqual([])
})

test('the header is the table line above a rule line; a headerless table and CRLF read all their rows', () => {
  const headerless = '## Sprint history\n\n| `S001_A` | 2026-11-01 | — | |\n| `S002_B` | 2026-11-02 | — | |\n'
  expect(readRoadmap(headerless)).toMatchObject({ found: 2, skipped: 0 })
  expect(parseRoadmap(headerless).map(row => row.n)).toEqual([1, 2])
  const crlf = table('| `S001_A` | | | |', '| Odd | | | |').replace(/\n/g, '\r\n')
  expect(readRoadmap(crlf)).toMatchObject({ found: 2, skipped: 1 })
  // A second table's header, followed by its rule, is no skipped row.
  const two = table('| `S001_A` | | | |', '', '| Other | Table |', '|---|---|', '| `S002_B` | | | |')
  expect(readRoadmap(two)).toMatchObject({ found: 2, skipped: 0 })
})

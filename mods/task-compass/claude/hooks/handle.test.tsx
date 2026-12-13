import { expect, test } from 'claude-code/testing'
import type { EngineInterface, On } from 'claude-code'
import { legendRows } from './view'

// The resize handle under the Sprints panel (ADR-0052): a `Client` the board
// draws where the surface's table has one, whose drags hold the board's
// columns at a height, per surface, until a double press lets them go.

const GOALS = `# Project

## Sprint 1 — Setup
- [x] Scaffold the mod

## Sprint 2 — Timeline
- [>] Draw the rails
- [ ] Draw the cards
`

const PANE = {
  plugin: 'task-compass',
  component: 'Pane',
  requestId: 'task-compass',
  props: {
    title: 'Compass',
    isFocused: false,
    bodyColumns: 76,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 40 },
    view: {},
  },
} as const

const HANDLE = 'sprints-handle'

/** The engine beneath the mod: a .ai/GOALS.md kept in memory in /p. */
const engine = (on: On, goals = GOALS) => {
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__task-compass__${e.name}` } }))
  on('tool.describe', (_, e) => ({ description: e.description }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('classic.CwdChanged', () => ({}))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('session.cwd', () => ({ value: '/p' }))
  on('fs.stat', (_, e) => {
    if (!/[\\/]p[\\/]\.ai[\\/]GOALS\.md$/.test(e.path)) throw new Error('ENOENT')
    return { value: { kind: 'file', size: goals.length, mtimeMs: 1, isLink: false } }
  })
  on('fs.read', () => ({ value: goals }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('ui.message', () => ({}))
  on('ui.render', { component: 'Pane', requestId: 'task-compass' }, ($, e) => {
    const { Box } = $.ui.resolve(e)

    return <Box />
  })
}

type Mounted = Awaited<ReturnType<EngineInterface['ui']['mount']>>

/** The height the board's body is held at; undefined while it sizes itself. */
const heldAt = async (ui: Mounted) => ((await ui.find({ key: 'sprints-handle-body' }))?.props as { height?: number } | undefined)?.height

/** The rows the handle is told the columns take. */
const handleRows = async (ui: Mounted) => ((await ui.find({ key: HANDLE }))?.props as { props?: { rows?: number } } | undefined)?.props?.rows

for (const surface of ['terminal', 'desktop'] as const) {
  test(`a drag on the handle under the board holds its columns at the rows dragged to, and a double press lets them go (${surface})`, async ($, on) => {
    engine(on)
    await $.session.start({ cwd: '/p', surface, isInteractive: true })
    const ui = await $.ui.mount({ ...PANE, surface })
    expect(await ui.find({ type: 'Client', key: HANDLE })).toBeDefined()
    expect(await heldAt(ui)).toBeUndefined()
    // Automatic: the longest column as drawn (Sprint 2: header, progress, its fold toggle and two stories, or so), what a drag starts from.
    const auto = (await handleRows(ui))!
    expect(auto).toBeGreaterThan(0)

    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: 9, button: 'left', in: HANDLE })
    expect(await heldAt(ui)).toBe(auto + 9)
    expect(await handleRows(ui)).toBe(auto + 9)
    await ui.pointer({ type: 'up', x: 10, y: 9, button: 'left', in: HANDLE })
    expect(await heldAt(ui)).toBe(auto + 9)

    // A double press: back to automatic.
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    expect(await heldAt(ui)).toBeUndefined()
    expect(await handleRows(ui)).toBe(auto)
    await ui.unmount()
  })

  test(`a drag never holds the board's body under 9 rows (6 for its columns), a row more where the legend wraps, and up and down nudge it a row (${surface})`, async ($, on) => {
    engine(on)
    await $.session.start({ cwd: '/p', surface, isInteractive: true })
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: -40, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'up', x: 10, y: -40, button: 'left', in: HANDLE })
    // The desktop's legend (with the version) wraps to a second row at 76 columns, so its floor is a row higher (S019.T032).
    const floor = surface === 'desktop' ? 10 : 9
    expect(await heldAt(ui)).toBe(floor)
    await ui.key({ key: 'down', in: HANDLE })
    await ui.key({ key: 'down', in: HANDLE })
    await ui.key({ key: 'up', in: HANDLE })
    expect(await heldAt(ui)).toBe(floor + 1)
    await ui.key({ key: 'r', in: HANDLE })
    expect(await heldAt(ui)).toBeUndefined()
    await ui.unmount()
  })
}

// A held board's columns make room for the open card under them (S019.T022): the card's rows come off their room,
// so the columns fold their leading done stories rather than being cut at the bottom.
const DONE_FIRST = `# Project

## Sprint 1 — Setup
- [x] One
- [x] Two
- [x] Three
- [x] Four
- [>] Scaffold the mod
- [ ] Draw the cards
`

for (const surface of ['terminal', 'desktop'] as const) {
  test(`with the board held, an open card takes its rows from the columns' room (${surface})`, async ($, on) => {
    engine(on, DONE_FIRST)
    await $.session.start({ cwd: '/p', surface, isInteractive: true })
    const ui = await $.ui.mount({ ...PANE, surface })
    const auto = (await handleRows(ui))!
    // Held at 14 rows: 11 for the columns, enough for every story unfolded.
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: 14 - auto, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'up', x: 10, y: 14 - auto, button: 'left', in: HANDLE })
    expect(await heldAt(ui)).toBe(14)
    expect(await ui.find({ key: 's1-done' })).toBeUndefined()
    expect(await ui.find({ key: 'st1.6' })).toBeDefined()
    // The open card takes six of them (its margin, three lines and its frame): the done stories fold, the pressed story stays.
    await ui.press({ key: 'st1.6' })
    expect(await ui.find({ key: 'open-card' })).toBeDefined()
    expect(await ui.find({ key: 's1-done' })).toBeDefined()
    expect(await ui.find({ key: 'st1.6' })).toBeDefined()
    await ui.press({ key: 'st1.6' })
    expect(await ui.find({ key: 's1-done' })).toBeUndefined()
    await ui.unmount()
  })
}

test('a terminal measures a drag from where the handle now is, a desktop from where it was at the press', async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  for (const [surface, back] of [
    // Down 10, then back up 4: the terminal's region moved down 10 with the board, so the pointer is at -4 there; a desktop says 6.
    ['terminal', -4],
    ['desktop', 6],
  ] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    const auto = (await handleRows(ui))!
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: 10, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: back, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'up', x: 10, y: back, button: 'left', in: HANDLE })
    expect(await heldAt(ui)).toBe(auto + 6)
    await ui.unmount()
  }
})

test("a height held on one surface leaves the other's board sizing itself", async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const term = await $.ui.mount({ ...PANE, surface: 'terminal' })
  await term.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
  await term.pointer({ type: 'move', x: 10, y: 12, button: 'left', in: HANDLE })
  await term.pointer({ type: 'up', x: 10, y: 12, button: 'left', in: HANDLE })
  expect(await heldAt(term)).toBeDefined()
  await term.unmount()
  const desk = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await heldAt(desk)).toBeUndefined()
  await desk.unmount()
})

for (const surface of ['mobile', 'vscode'] as const) {
  test(`${surface} has no Client: no handle, and a held height does not apply there`, async ($, on) => {
    engine(on)
    await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
    // Held on the terminal first, so a surface that ignored the surface key would show it.
    const term = await $.ui.mount({ ...PANE, surface: 'terminal' })
    await term.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await term.pointer({ type: 'move', x: 10, y: 12, button: 'left', in: HANDLE })
    await term.unmount()
    const ui = await $.ui.mount({ ...PANE, surface })
    expect(await ui.findAll({ type: 'Client' })).toHaveLength(0)
    expect(await heldAt(ui)).toBeUndefined()
    expect(await ui.find({ text: /Draw the rails/ })).toBeDefined()
    await ui.unmount()
  })
}

test('the handle lies on the board frame: a terminal redraws the bottom edge around the grip, a desktop draws a bar at the foot of the row', async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect((await ui.find({ key: 'sprints-handle-slot' }))?.props).toMatchObject({ position: 'absolute', bottom: 0, left: 0, height: 1, width: 76 })
    const drawn = JSON.stringify(await ui.drawn({ in: HANDLE }))
    if (surface === 'terminal') expect(drawn).toContain('└─')
    else expect(await ui.find({ key: 'sprints-handle-bar' })).toBeDefined()
    await ui.unmount()
  }
})

test('a drag on the plan handle resizes the Plan panel of a forge project', async ($, on) => {
  const conf = 'tracker = gitlab\ngitlab_project = group/demo\n'
  const plan = '# Plan\n\nLast updated: 2026-05-02.\n\n## Current state\n\nRunning.\n\n## Next action\n\nTake one.\n'
  on('fs.stat', (_, e) => {
    const file = /[\\/]p[\\/]tracker\.conf$/.test(e.path) ? conf : /[\\/]p[\\/]\.ai[\\/]20\.PLAN\.md$/.test(e.path) ? plan : undefined
    if (file === undefined) throw new Error('ENOENT')
    return { value: { kind: 'file', size: file.length, mtimeMs: 1, isLink: false } }
  })
  on('fs.read', (_, e) => ({ value: /tracker\.conf$/.test(e.path) ? conf : plan }))
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('tool.register', (_, e) => ({ value: { tool: `mcp__task-compass__${e.name}` } }))
  on('tool.describe', (_, e) => ({ description: e.description }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('session.cwd', () => ({ value: '/p' }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('ui.message', () => ({}))
  on('ui.render', { component: 'Pane', requestId: 'task-compass' }, ($, e) => {
    const { Box } = $.ui.resolve(e)

    return <Box />
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const key = 'plan-handle'
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect(await ui.find({ text: /GITLAB GROUP\/DEMO/ })).toBeDefined()
    expect(await ui.find({ key: 'sprints-handle' })).toBeUndefined()
    const rowsOf = async () => ((await ui.find({ key }))?.props as { props?: { rows?: number } } | undefined)?.props?.rows
    const auto = (await rowsOf())!
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: key })
    await ui.pointer({ type: 'move', x: 10, y: 7, button: 'left', in: key })
    await ui.pointer({ type: 'up', x: 10, y: 7, button: 'left', in: key })
    expect(await rowsOf()).toBe(auto + 7)
    expect(((await ui.find({ key: `${key}-body` }))?.props as { height?: number } | undefined)?.height).toBe(auto + 7)
    await ui.unmount()
  }
})

// The status legend wraps to the frame's inner width, and the frame counts every row it takes (S019.T032).
const withColumns = (bodyColumns: number, surface: 'terminal' | 'desktop') => ({ ...PANE, surface, props: { ...PANE.props, bodyColumns } })

test('a narrow desktop pane counts the legend rows it wraps to: the frame is as many rows taller, so no row of it falls under the bottom border', async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  const wide = await $.ui.mount(withColumns(120, 'desktop'))
  const wideRows = (await handleRows(wide))!
  await wide.unmount()
  // 85 columns is the boundary: 81 inner cells hold the whole legend by count, but a desktop's content box can be a cell short.
  for (const columns of [85, 76, 60, 40]) {
    const narrow = await $.ui.mount(withColumns(columns, 'desktop'))
    const extra = legendRows(columns - 5, true) - 1
    expect(extra).toBeGreaterThan(0)
    expect(await handleRows(narrow)).toBe(wideRows + extra)
    await narrow.unmount()
  }
})

test('a held board keeps the whole wrapped legend inside its frame: a drag cannot hold it under the legend, and the columns give up the extra row', async ($, on) => {
  engine(on, DONE_FIRST)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  const hold = async (columns: number, rows: number) => {
    const ui = await $.ui.mount(withColumns(columns, 'desktop'))
    const auto = (await handleRows(ui))!
    await ui.pointer({ type: 'down', x: 10, y: 0, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'move', x: 10, y: rows - auto, button: 'left', in: HANDLE })
    await ui.pointer({ type: 'up', x: 10, y: rows - auto, button: 'left', in: HANDLE })
    const held = await heldAt(ui)
    const folded = (await ui.find({ key: 's1-done' })) !== undefined
    await ui.unmount()

    return { held, folded }
  }
  // Dragged to the floor: the body is held at the header, the margin, the columns' floor and every legend row.
  expect((await hold(120, 1)).held).toBe(9)
  expect((await hold(76, 1)).held).toBe(2 + 6 + legendRows(71, true))
  expect((await hold(40, 1)).held).toBe(2 + 6 + legendRows(35, true))
  // Held at 13 rows: a wide pane's 10 column rows show every story, a wrapped legend leaves 9 and the leading done stories fold.
  expect((await hold(120, 13)).folded).toBe(false)
  expect((await hold(76, 13)).folded).toBe(true)
})

test('legendRows counts the rows legendLayout lays the status legend in, the version a last item on a desktop only', () => {
  // The six items are 9, 7, 13, 11, 9 and 6 cells with a gap of 2: 65 cells in a row; the version adds 2 + 14.
  expect(legendRows(200, false)).toBe(1)
  expect(legendRows(65, false)).toBe(1)
  expect(legendRows(64, false)).toBe(2)
  expect(legendRows(200, true)).toBe(1)
  expect(legendRows(81, true)).toBe(1)
  expect(legendRows(80, true)).toBe(2)
  expect(legendRows(72, true)).toBe(2)
  expect(legendRows(30, false)).toBe(3)
  expect(legendRows(30, true)).toBe(4)
  // Never under one row, however narrow the frame: each item takes a row of its own at worst.
  expect(legendRows(1, false)).toBe(6)
  expect(legendRows(1, true)).toBe(7)
  expect(legendRows(0, true)).toBe(7)
})

// S019.T032 live check: a desktop laid the wrapping legend out with a row the frame had not counted, so the rows are laid out here.
type Drawn = { key?: unknown; type: string; text?: string; props: Record<string, unknown>; children?: Drawn[] }
const said = (node: Drawn): string => `${node.text ?? ''}${(node.children ?? []).map(said).join(' ')}`

test('a desktop legend is laid out in exactly legendRows(...) row Boxes, none wrapping, the version in the last', async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  for (const columns of [66, 67, 68, 69]) {
    const ui = await $.ui.mount(withColumns(columns, 'desktop'))
    const count = legendRows(columns - 5, true)
    expect(count).toBeGreaterThan(1)
    const rows = ((await ui.findAll({ type: 'Box' })) as Drawn[]).filter(one => typeof one.key === 'string' && one.key.startsWith('legend-row-'))
    expect([columns, rows.length]).toEqual([columns, count])
    for (const row of rows) expect(row.props.flexWrap).toBeUndefined()
    // An item that shrank would wrap inside its row and make it two lines tall: the 0.15.1 fault again.
    for (const row of rows) for (const item of row.children ?? []) expect([said(item), item.props.flexShrink]).toEqual([said(item), 0])
    const last = said(rows[rows.length - 1]!)
    expect(last).toContain('DONE')
    expect(last).toContain('COMPASS')
    expect(said(rows[0]!)).not.toContain('COMPASS')
    await ui.unmount()
  }
})

test('the desktop open card is outlined by anchored edges and spares a cell of width, the terminal keeps its border', async ($, on) => {
  // A title of one long word is cut at exactly the wrap width, so a line as wide as the card allows shows.
  engine(on, GOALS.replace('Draw the rails', 'x'.repeat(200)))
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'st2.1' })
  const card = ((await ui.findAll({ type: 'Box' })) as Drawn[]).find(one => one.key === 'open-card')!
  expect(card.props.width).toBe(PANE.props.bodyColumns - 4 - 1)
  const edges = (card.children ?? []).filter(one => one.props.position === 'absolute')
  expect(edges.length).toBe(4)
  // The card's text wraps a cell short of its content box (width less paddingX 2 each side), so a box measured a cell narrow does not re-wrap it.
  const lines = (card.children ?? []).filter(one => one.type === 'Text').map(one => (one.children ?? []).map(part => (typeof part === 'string' ? part : said(part))).join(''))
  expect(lines.length).toBeGreaterThan(0)
  for (const line of lines) expect([line, line.length <= (card.props.width as number) - 4 - 1]).toEqual([line, true])
  for (const edge of edges) {
    // No fixed offset from the far side (top: height - 1, left: width - 1): each edge is anchored to the card's own box.
    expect(edge.props.top === 0 || edge.props.bottom === 0).toBe(true)
    expect(edge.props.left === 0 || edge.props.right === 0).toBe(true)
  }
  await ui.unmount()
})

import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput, EngineInterface, On, Register } from 'claude-code'

import { engine, populate, priced, TREE, usage } from '../preview/fixtures'
import { SVG_OPACITY } from './design'
import { sessionsLayout, stateRowFields, tableColumns, typesRows, VERSION } from './panel'
// The theme key each role paints with (ADR-0071 clause 1), written out so a wrong ROLE entry fails here.
const KEY = { primary: 'text', body: 'inactive', label: 'subtle', accent: 'suggestion', caution: 'warning', critical: 'error', positive: 'success', line: 'promptBorder', series: 'merged' } as const

// The Sessions panel (ADR-0047) in agent-watch's own pane: one fixture of a
// session, an orchestrator run and a Workflow run, tracked through the mod's
// own hooks (an inline plugin cannot write another plugin's state).


const PANE = {
  plugin: 'agent-watch',
  component: 'Pane',
  requestId: 'agent-watch',
  props: {
    title: 'Agents',
    isFocused: false,
    bodyColumns: 80,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 60 },
    view: {},
  },
} as const
const TALL = { ...PANE.props, scroll: { offset: 0, bodyRows: 90 } }
const SURFACES = ['terminal', 'desktop'] as const

const mount = (
  $: EngineInterface,
  surface: (typeof SURFACES)[number],
  props: Record<string, unknown> = TALL,
  columns?: number,
) => $.ui.mount({ ...PANE, surface, props: { ...PANE.props, ...props, ...(columns === undefined ? {} : { bodyColumns: columns }) } })

test('the pane is the Sessions panel: this session, the ORCH run, a Workflow run, their members with captions', TREE, async ($, on) => {
  await populate($, on)
  for (const surface of SURFACES) {
    const ui = await mount($, surface)
    const text = async (pattern: RegExp) => (await ui.find({ text: pattern }))?.text
    expect(await text(/^SESSIONS$/)).toBeDefined()
    expect(await text(/^3 RUNNING$/)).toBeDefined()
    expect(await text(/^THIS SESSION$/)).toBeDefined()
    expect(await text(/^ORCH BALANCED$/)).toBeDefined()
    expect(await text(/^WF review$/)).toBeDefined()
    // The orchestrator's tasks are its members; the worker's agent is not drawn twice.
    expect(await text(/T1 · builder · Write the model/)).toBeDefined()
    expect(await text(/WAITS ON T1, T2/)).toBeDefined()
    expect((await ui.findAll({ text: /T1 builder/ })).length).toBe(0)
    // A member's caption and a failed member's word.
    expect(await text(/2 CALLS/)).toBeDefined()
    expect(await text(/Explore · review:tests/)).toBeDefined()
    // A row is pressed to select it, so its key is the row's.
    // A desktop's Button is blanks laid over the row's name, the name itself a Text before it (TASK-0241).
    const rowFor = async (name: RegExp) => {
      const all = await ui.findAll({})
      return all.find((one, i) => one.type === 'Button' && name.test(wordsNodeAt(all, i)?.text ?? ''))
    }
    expect((await rowFor(/Explore · Scan docs/))?.key).toBe('row-id-Scan docs')
    expect((await rowFor(/T2 · reviewer/))?.key).toBe('row-task-T2')
    // Heads are bold.
    expect((await ui.findAll({ type: 'Text', text: /^THIS SESSION$/ })).map(one => one.props.weight)).toContain('bold')
    await ui.unmount()
  }
})

test('rows are coloured by state, never by session: running accent, failed critical, blocked caution, queued label', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal')
  const colour = async (pattern: RegExp) => (await ui.findAll({ type: 'Text', text: pattern })).map(one => one.props.color)
  expect(await colour(/^ ?BLOCKED$/)).toContain(KEY.caution)
  expect(await colour(/^ ?FAILED$/)).toContain(KEY.critical)
  expect(await colour(/^ ?QUEUED$/)).toContain(KEY.label)
  expect(await colour(/^ ?RUNNING$/)).toContain(KEY.accent)
  const glyphs = (await ui.findAll({ type: 'Text', text: /[⬢●◆▲□○■] $/ })).map(one => one.props.color)
  for (const tone of [KEY.accent, KEY.critical, KEY.caution]) expect(glyphs).toContain(tone)
  expect(glyphs).not.toContain(KEY.series)
  // A member row carries its state's glyph, so the fixed square is only a done one.
  const squares = (await ui.findAll({ type: 'Text', text: /■ $/ })).map(one => one.props.color)
  for (const tone of [KEY.critical, KEY.caution, KEY.accent]) expect(squares).not.toContain(tone)
  // No Text in the pane is a session tone.
  expect((await ui.findAll({ type: 'Text' })).map(one => one.props.color)).not.toContain(KEY.series)
  await ui.unmount()
})

test('the tree is a sunburst: an Svg on the desktop, a Raster of braille on the terminal, drawn by state, without a hue', TREE, async ($, on) => {
  await populate($, on)
  const desktop = await mount($, 'desktop')
  const svg = await desktop.find({ type: 'Svg' })
  expect(svg?.props.source).toMatch(/^<svg /)
  // Monochrome: the state shows by shape (hatch failed, dots blocked, hollow queued, solid running), never by a colour.
  const source = String(svg?.props.source)
  expect(source).toContain('fill="url(#aw-hatch)"')
  expect(source).toContain('fill="url(#aw-dots)"')
  expect(source).toContain('fill="none"')
  expect(source).toContain(`fill="currentColor" fill-opacity="${SVG_OPACITY.faint}"`)
  expect(source).not.toMatch(/#[0-9a-fA-F]{6}/)
  expect(source).not.toContain('white')
  expect(String(svg?.props.alt)).toMatch(/running/)
  expect(svg?.props.isInteractive).toBe(true)
  expect(await desktop.find({ type: 'Raster' })).toBeUndefined()
  await desktop.unmount()

  const terminal = await mount($, 'terminal')
  const raster = await terminal.find({ type: 'Raster' })
  expect(raster).toBeDefined()
  expect(atob(String(raster?.props.cells)).length).toBe(Number(raster?.props.columns) * Number(raster?.props.rows) * 12)
  expect(await terminal.find({ type: 'Svg' })).toBeUndefined()
  await terminal.unmount()

  // A pane too short for it leaves the terminal's chart out; a desktop's is never hidden for height (the pane scrolls).
  const short = await mount($, 'desktop', { scroll: { offset: 0, bodyRows: 30 } })
  expect(await short.find({ type: 'Svg' })).toBeDefined()
  await short.unmount()
  const shortTerminal = await mount($, 'terminal', { scroll: { offset: 0, bodyRows: 20 } })
  expect(await shortTerminal.find({ type: 'Raster' })).toBeUndefined()
  await shortTerminal.unmount()
})

test('pressing a row selects it, outlines its arc and fills the selected panel; pressing it again clears it', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'desktop')
  const source = async () => String((await ui.find({ type: 'Svg' }))?.props.source)
  // The head row, and the panel's name and path while this session is the one shown.
  const sessions = async () => (await ui.findAll({ type: 'Text', text: /^THIS SESSION$/ })).length
  // The selected arc is the one sector outlined at full strength; a mod paints no fill at all (ADR-0071), so no Box carries one.
  const outlined = async () => (await source()).match(/stroke-opacity="1" stroke-width="[\d.]+" fill-rule/g)?.length ?? 0
  const fills = async () => (await ui.findAll({ type: 'Box' })).filter(one => one.props.backgroundColor !== undefined).length
  const peak = async () => (await ui.findAll({ type: 'Text', text: /^›.*Scan docs$/ })).map(one => [one.props.color, one.props.weight])
  // Nothing selected: this session in the panel, no arc outlined.
  expect(await outlined()).toBe(0)
  expect(await sessions()).toBe(3)
  expect(await peak()).toEqual([])
  await ui.press({ key: 'row-id-Scan docs' })
  expect(await outlined()).toBe(1)
  expect(await ui.find({ type: 'Text', text: /^THIS SESSION \/ Explore · Scan docs$/ })).toBeDefined()
  expect(await sessions()).toBe(1)
  // The selected row is the peak: primary, bold and marked with `›`, never a fill.
  expect(await peak()).toEqual([[KEY.primary, 'bold']])
  expect(await fills()).toBe(0)
  await ui.press({ key: 'row-id-Scan docs' })
  expect(await outlined()).toBe(0)
  expect(await sessions()).toBe(3)
  expect(await peak()).toEqual([])
  await ui.unmount()
})

test('the selected panel shows path, state, progress, duration, tokens and children; OPEN TRANSCRIPT opens the transcript', TREE, async ($, on) => {
  const { said } = await populate($, on)
  const ui = await mount($, 'terminal')
  const has = async (pattern: RegExp) => (await ui.findAll({ type: 'Text', text: pattern })).length > 0
  expect(await has(/^SELECTED$/)).toBe(true)
  // This session by default: no transcript to open.
  expect(await ui.find({ key: 'transcript' })).toBeUndefined()
  await ui.press({ key: 'row-id-Scan docs' })
  expect(await has(/^THIS SESSION \/ Explore · Scan docs$/)).toBe(true)
  expect(await has(/^ RUNNING$/)).toBe(true)
  expect(await has(/^0\/1$/)).toBe(true)
  expect(await has(/^· 0%$/)).toBe(true)
  expect(await has(/^00:00:0\d$/)).toBe(true)
  expect(await has(/^—$/)).toBe(true)
  expect(await ui.find({ type: 'Button', key: 'transcript' })).toBeDefined()
  expect(await has(/^OPEN TRANSCRIPT$/)).toBe(true)
  await ui.press({ key: 'transcript' })
  expect(said.views).toEqual([{ agentId: 'id-Scan docs' }])
  // A queued task has no transcript to open.
  await ui.press({ key: 'row-task-T3' })
  expect(await has(/^ QUEUED$/)).toBe(true)
  expect(await ui.find({ key: 'transcript' })).toBeUndefined()
  await ui.unmount()
})

test('the transcript stays reachable when the full panel does not fit: a one-line strip with OPEN TRANSCRIPT', TREE, async ($, on) => {
  const { said } = await populate($, on)
  let strips = 0
  for (const bodyRows of [24, 28, 32, 36, 40, 44]) {
    said.views.length = 0
    const ui = await mount($, 'terminal', { scroll: { offset: 0, bodyRows } })
    const has = async (pattern: RegExp) => (await ui.findAll({ type: 'Text', text: pattern })).length > 0
    // Whenever the panel is not drawn, a strip stands in for it: the selection in one line.
    if (await has(/^SELECTED$/)) {
      await ui.unmount()
      continue
    }
    strips++
    expect(await ui.find({ key: 'transcript' })).toBeUndefined()
    await ui.press({ key: 'row-id-Scan docs' })
    expect(await has(/^Explore · Scan docs$/)).toBe(true)
    expect(await has(/RUNNING/)).toBe(true)
    expect(await has(/ · 0\/1 · 0 TOK$/)).toBe(true)
    expect(await ui.find({ type: 'Button', key: 'transcript' })).toBeDefined()
    await ui.press({ key: 'transcript' })
    expect(said.views).toEqual([{ agentId: 'id-Scan docs' }])
    await ui.press({ key: 'row-id-Scan docs' })
    await ui.unmount()
  }
  expect(strips).toBeGreaterThan(0)
})

test('the selected panel is funded before the KPI row', TREE, async ($, on) => {
  await populate($, on)
  const shows = async (bodyRows: number) => {
    const ui = await mount($, 'terminal', { scroll: { offset: 0, bodyRows } })
    const found = { panel: (await ui.findAll({ type: 'Text', text: /^SELECTED$/ })).length > 0, kpi: (await ui.findAll({ type: 'Text', text: /^PROGRESS$/ })).length > 1 }
    await ui.unmount()
    return found
  }
  // The shortest pane that draws the panel has no KPI row yet; with more rows it does.
  let first: number | undefined
  for (let rows = 24; rows <= 90 && first === undefined; rows++) if ((await shows(rows)).panel) first = rows
  expect(first).toBeDefined()
  expect((await shows(first!)).panel).toBe(true)
  expect((await shows(first! - 1)).panel).toBe(false)
  expect((await shows(first!)).kpi).toBe(false)
  expect((await shows(90)).kpi).toBe(true)
})

test('the KPI row is five stat blocks in one divided row: label, tabular value, unit and caption', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal')
  const texts = await ui.findAll({ type: 'Text' })
  // 2 of 6 steps, six agents (three running), the 1.2k tokens of the failed one, one failed (the value in the critical colour, out of limits).
  for (const [title, value, ink] of [[/^PROGRESS$/, '33', 'primary'], [/^AGENTS$/, '6', 'primary'], [/^TOKENS$/, '1.2k', 'primary'], [/^FAILED$/, '1', 'critical']] as const) {
    const at = texts.findIndex((one, i) => title.test(one.text ?? '') && texts[i + 1]?.text === value)
    expect(at).toBeGreaterThan(-1)
    expect(texts[at]?.props).toMatchObject({ color: KEY.label, size: 'caption' })
    expect(texts[at + 1]?.props).toMatchObject({ color: KEY[ink], size: 'title', tabular: true })
  }
  const has = (pattern: RegExp, color?: string) => texts.some(one => pattern.test(one.text ?? '') && (color === undefined || one.props.color === color))
  expect(has(/^ %$/, KEY.label)).toBe(true)
  // TOKENS carries its unit under the value, as a caption.
  const tokens = texts.findIndex((one, i) => /^TOKENS$/.test(one.text ?? '') && texts[i + 1]?.text === '1.2k')
  expect(texts[tokens + 2]?.text).toBe('TOK')
  expect(has(/^2\/6 STEPS$/, KEY.label)).toBe(true)
  expect(has(/^3 RUNNING$/, KEY.label)).toBe(true)
  // The stats are divided by three `│` columns in `line`.
  expect(texts.filter(one => one.text === '│' && one.props.color === KEY.line).length).toBeGreaterThanOrEqual(9)
  // The legend: a glyph and a word per state.
  for (const word of [/^ RUNNING$/, /^ DONE$/, /^ FAILED$/, /^ BLOCKED$/, /^ QUEUED$/, /^ STOPPED$/]) expect(has(word, KEY.label)).toBe(true)
  await ui.unmount()
})

test('the panel is one bracketed frame: four primary corners, and the selected panel and the KPI stats inside add none', TREE, async ($, on) => {
  await populate($, on)
  // Desktop: the frame has no fill (a mod paints no background) and has four line edges and four primary bracket corners (eight arms), drawn without a height.
  const desktop = await mount($, 'desktop')
  const boxes = await desktop.findAll({ type: 'Box' })
  expect(boxes.filter(one => one.props.backgroundColor !== undefined).length).toBe(0)
  const framed = boxes.filter(one => one.props.paddingX === 2 && one.props.paddingY === 1 && one.props.width === PANE.props.bodyColumns)
  expect(framed.length).toBe(1)
  expect(framed[0]?.props.height).toBeUndefined()
  expect((await desktop.findAll({ type: 'Text', text: /^SELECTED$/ })).length).toBe(1)
  expect(boxes.filter(one => one.props.borderStyle === 'single' && one.props.borderColor === KEY.primary).length).toBe(8)
  await desktop.unmount()

  // Terminal: a `single` line border and the four corner glyphs in the primary role.
  const terminal = await mount($, 'terminal')
  for (const glyph of ['┌', '┐', '└', '┘']) {
    const found = await terminal.findAll({ type: 'Text', text: glyph })
    expect(found.length).toBe(1)
    expect(found[0]?.props.color).toBe(KEY.primary)
  }
  const bordered = (await terminal.findAll({ type: 'Box' })).filter(one => one.props.borderStyle === 'single' && one.props.borderColor === KEY.line && one.props.width === PANE.props.bodyColumns)
  expect(bordered.length).toBe(1)
  await terminal.unmount()
})

test('the chart takes 85% of the pane: a Raster of 0.85 x the columns, an Svg sized in pixels, never smaller than its slot', TREE, async ($, on) => {
  await populate($, on)
  for (const bodyColumns of [60, 100]) {
    const columns = Math.round(0.85 * bodyColumns)
    const terminal = await mount($, 'terminal', { scroll: { offset: 0, bodyRows: 200 } }, bodyColumns)
    expect((await terminal.find({ type: 'Raster' }))?.props).toMatchObject({ columns, rows: Math.floor(columns / 2) })
    await terminal.unmount()
  }
  // Short of room the terminal's chart shrinks rather than push the table out: still round, fewer columns.
  const capped = await mount($, 'terminal', { scroll: { offset: 0, bodyRows: 50 } }, 100)
  const small = (await capped.find({ type: 'Raster' }))?.props as { columns: number; rows: number }
  expect(small.columns).toBeLessThan(85)
  expect(small.columns).toBe(small.rows * 2)
  expect(small.rows).toBeGreaterThanOrEqual(7)
  await capped.unmount()

  // The desktop's chart is 85% of the pane wide at every width and height, given in pixels (an interactive Svg's frame has no size of its own), and drawn at that size.
  for (const bodyColumns of [60, 100, 140]) {
    for (const bodyRows of [40, 70]) {
      const desktop = await mount($, 'desktop', { scroll: { offset: 0, bodyRows } }, bodyColumns)
      const svg = await desktop.find({ type: 'Svg' })
      const px = Math.max(220, Math.round(0.85 * bodyColumns * 7.2))
      expect(svg?.props.width).toBe(px)
      expect(svg?.props.height).toBe(px)
      expect(String(svg?.props.source)).toContain(`viewBox="0 0 ${px} ${px}"`)
      await desktop.unmount()
    }
  }
})

test('the table, the selected panel and the strip show CODE · full name, the code in the label role', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal')
  const codes = async (pattern: RegExp) => (await ui.findAll({ type: 'Text', text: pattern })).filter(one => one.props.color === KEY.label)
  const before = (await codes(/^A\d\d ·$/)).length
  expect(before).toBeGreaterThan(0)
  expect((await ui.findAll({ type: 'Text', text: /^Explore · Scan docs$/ })).length).toBeGreaterThan(0)
  await ui.press({ key: 'row-id-Scan docs' })
  // The selected panel adds the code before the name, beside the table's.
  expect((await codes(/^A\d\d ·$/)).length).toBeGreaterThan(before)
  // The table's row now leads with `›` (the selection), so the full name stands plain in the panel and marked in the table.
  expect((await ui.findAll({ type: 'Text', text: /^›?Explore · Scan docs$/ })).length).toBeGreaterThan(1)
  await ui.unmount()
})

test('the selected panel\'s title carries the member\'s state glyph and tone, and a session its hexagon', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal')
  expect((await ui.findAll({ type: 'Text', text: /^⬢$/ })).length).toBeGreaterThan(0)
  // A failed member: the failed glyph in the critical role, beside the panel's own title.
  const before = (await ui.findAll({ type: 'Text', text: /^◆$/ })).length
  await ui.press({ key: 'row-id-review:tests' })
  const glyphs = await ui.findAll({ type: 'Text', text: /^◆$/ })
  // The panel adds two: its title's, and its State line's.
  expect(glyphs.length).toBe(before + 2)
  expect(glyphs.every(one => one.props.color === KEY.critical)).toBe(true)
  await ui.unmount()
})

const LIST = { key: 'toggle-list', hotkey: 's' } as const
const labelOf = async (ui: { find: (q: Record<string, unknown>) => Promise<{ text?: string } | undefined> }, key: string) => (await ui.find({ type: 'Button', key }))?.text

test('the toggle hangs directly under THIS SESSION\'s row, indented like its members; `s` on the terminal; folded it leaves that row and the toggle', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal')
  const has = async (pattern: RegExp) => (await ui.findAll({ type: 'Text', text: pattern })).length > 0
  const order = async () => (await ui.findAll({})).filter(one => one.type === 'Button').map(one => one.key)
  let keys = await order()
  const main = keys.find(key => String(key).startsWith('row-'))!
  // The first press of a row is THIS SESSION's; the toggle is the next Button, before any member's row.
  expect(keys[keys.indexOf(main) + 1]).toBe(LIST.key)
  expect(keys.indexOf(LIST.key)).toBeLessThan(keys.indexOf('row-id-Scan docs'))
  expect((await ui.find({ type: 'Button', key: LIST.key }))?.props.hotkey).toBe('s')
  expect(((await ui.find({ type: 'Button', key: LIST.key }))?.children?.[0] as { props: { color: string } }).props.color).toBe(KEY.body)
  expect(await labelOf(ui, LIST.key)).toBe('▾ HIDE')
  expect(await has(/^STEPS$/)).toBe(true)
  await ui.press({ key: LIST.key })
  // Folded: THIS SESSION's row and the toggle, with the counts; the table's head stays, everything under the toggle goes.
  keys = await order()
  expect(keys.filter(key => String(key).startsWith('row-'))).toEqual([main])
  expect(await ui.find({ key: 'row-id-Scan docs' })).toBeUndefined()
  expect(await labelOf(ui, LIST.key)).toMatch(/^▸ SHOW \d+ SESSIONS · \d+ AGENTS$/)
  expect(await has(/^STEPS$/)).toBe(true)
  // The rest of the panel stays.
  expect(await ui.find({ type: 'Raster' })).toBeDefined()
  expect(await has(/^PROGRESS$/)).toBe(true)
  expect(await has(/^SELECTED$/)).toBe(true)
  await ui.unmount()
  // The state is an atom: a pane mounted afterwards draws it folded, and unfolds with the same toggle.
  const again = await mount($, 'terminal')
  expect(await labelOf(again, LIST.key)).toMatch(/^▸ SHOW/)
  await again.press({ key: LIST.key })
  expect(await again.find({ key: 'row-id-Scan docs' })).toBeDefined()
  expect(await labelOf(again, LIST.key)).toBe('▾ HIDE')
  await again.unmount()
  const desktop = await mount($, 'desktop')
  expect((await desktop.find({ type: 'Button', key: LIST.key }))?.props.hotkey).toBeUndefined()
  await desktop.unmount()
})

test('collapsing the list hands its rows to the chart: more chart rows at the same height', TREE, async ($, on) => {
  await populate($, on)
  const ui = await mount($, 'terminal', { scroll: { offset: 0, bodyRows: 56 } })
  const rowsOf = async () => ((await ui.find({ type: 'Raster' }))?.props as { rows: number }).rows
  const open = await rowsOf()
  await ui.press({ key: LIST.key })
  expect(await rowsOf()).toBeGreaterThan(open)
  await ui.unmount()
})

test('with nothing tracked the panel draws this session, idle, and says there is no subagent yet', async ($, on) => {
  mock.clock(on, { now: 1_000 })
  engine(on, { value: [] })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const ui = await mount($, 'terminal')
  expect(await ui.find({ text: /^SESSIONS$/ })).toBeDefined()
  expect(await ui.find({ text: /^0 RUNNING$/ })).toBeDefined()
  expect(await ui.find({ text: /^THIS SESSION$/ })).toBeDefined()
  expect(await ui.find({ text: /No subagent yet/ })).toBeDefined()
  expect(await ui.find({ text: /^ IDLE$/ })).toBeDefined()
  // A lone session has nothing to fold, and no chart to draw (one arc).
  expect(await ui.find({ key: LIST.key })).toBeUndefined()
  expect(await ui.find({ type: 'Raster' })).toBeUndefined()
  await ui.unmount()
})

// The accounting itself (pure): every part the layout draws is paid for, whatever the pane's height, width or surface.
const layoutOf = (over: Partial<Parameters<typeof sessionsLayout>[0]> = {}) => {
  const lines = over.lines ?? 15
  return sessionsLayout({ rows: 56, cols: 72, isTerminal: true, canChart: true, lines, shrink: budget => ({ lines: Math.min(lines, budget), apply: () => {} }), reservedRows: 0, ...over })
}

test('the layout never takes more rows than the pane has, folded or not, whatever its height, width, surface and the rows reserved above it', () => {
  const tight: number[] = []
  for (const isTerminal of [true, false]) {
    for (const cols of [40, 60, 100]) {
      for (const rows of [16, 30, 40, 46, 60, 120]) {
        for (const lines of [3, 15]) {
          for (const reservedRows of [0, 8, 20]) {
            for (const hasFold of [false, true]) {
              for (const isListCollapsed of hasFold ? [false, true] : [false]) {
                const layout = layoutOf({ rows, cols, isTerminal, lines, reservedRows, hasFold, isListCollapsed })
                // Wherever the chart is drawn the parts never exceed the pane, whatever is folded, the toggle line paid for.
                // A desktop's chart, KPI row and selected panel are never folded for height: its pane scrolls past them, so only a terminal's parts must fit.
                if (layout.hasChart && isTerminal) expect(layout.used <= rows).toBe(true)
                if (!isTerminal) expect(layout.hasKpi && layout.hasSelected).toBe(true)
                if (layout.hasChart && !isTerminal && layout.chartGap === 0) tight.push(layout.chartPx)
                if (!isTerminal) {
                  expect(layout.hasChart).toBe(true)
                  expect(layout.chartPx).toBe(Math.max(220, Math.round(0.85 * cols * 7.2)))
                  expect(layout.chartWidth).toBe(layout.chartPx)
                }
                // The strip's two rows are counted when the panel is not drawn.
                expect(layout.stripRows).toBe(layout.hasSelected ? 0 : 2)
                expect(layout.legendRows).toBe(Math.ceil(59 / (cols - 4)))
                // Nothing in the accounting is the board's.
                expect(layout).not.toHaveProperty('room')
              }
            }
          }
        }
      }
    }
  }
  // The tight tier never shrinks a desktop's chart: its markup is at least its slot.
  expect(tight.length).toBeGreaterThan(0)
  for (const px of tight) expect(px).toBeGreaterThanOrEqual(220)
})

test('the rows reserved above the panel are spent before the chart: the same pane, fewer chart rows', () => {
  // Rows to spare: the chart is at its share of the width either way, and the panel takes exactly what was reserved more.
  const roomy = layoutOf({ rows: 120 })
  const reserved = layoutOf({ rows: 120, reservedRows: 20 })
  expect(reserved.used).toBe(roomy.used + 20)
  expect(reserved.chartRows).toBe(roomy.chartRows)
  // Short of rows the reservation costs the chart and the parts that fold before it.
  const plain = layoutOf({ rows: 60 })
  const above = layoutOf({ rows: 60, reservedRows: 20 })
  expect(above.chartRows).toBeLessThan(plain.chartRows)
  expect(above.used).toBeLessThanOrEqual(60)
  expect(plain.hasKpi && plain.hasSelected).toBe(true)
  expect(above.hasKpi && above.hasSelected).toBe(false)
  // Nothing above a panel is the whole pane: a negative count is taken as none.
  expect(layoutOf({ rows: 120, reservedRows: -5 }).used).toBe(roomy.used)
})

test('collapsing the list gives the chart its rows in the accounting too: a folded list is this session\'s row, its blank line and the toggle', () => {
  const base = { rows: 56, hasFold: true }
  const expanded = layoutOf(base)
  const folded = layoutOf({ ...base, isListCollapsed: true })
  expect(folded.treeLines).toBe(3)
  expect(folded.chartRows).toBeGreaterThan(expanded.chartRows)
  expect(folded.used).toBeLessThanOrEqual(56)
})

test('the toggle line costs a short pane no chart: the tight tier pays for it with the blank line above THIS SESSION\'s row', () => {
  // 15 lines of heads and ledger tasks that cannot yield, with the toggle's line they are 16.
  const base = { rows: 32, shrink: () => ({ lines: 15, apply: () => {} }) }
  const withToggle = layoutOf({ ...base, hasFold: true })
  expect(withToggle.hasChart).toBe(true)
  expect(withToggle.headGap).toBe(0)
  expect(withToggle.used).toBeLessThanOrEqual(32)
  // Without a toggle there is nothing to pay for: the blank line stays.
  expect(layoutOf(base)).toMatchObject({ hasChart: true, headGap: 1 })
})

// task-orchestrator's run S01 as the engine holds it: three workers, all done.
const RUN = [
  { id: 'E1-engine', role: 'investigator', calls: 44, tokens: 817_000, ms: 104_000 },
  { id: 'E2-panels', role: 'investigator', calls: 26, tokens: 350_200, ms: 89_000 },
  { id: 'agent-3', role: 'tester', calls: 31, tokens: 2_500_000, ms: 312_000 },
] as const
// The kit loads an inline register without its closure: the run is a literal inside it.
const finished: Register = on => {
  on('session.start', async ($, e, next) => {
    const task = { requested: { model: 'sonnet', effort: 'medium' }, deps: [] as string[], createdAt: 1_000, status: 'done', startedAt: 1_000, observed: { model: 'claude-sonnet-5-5', effort: 'medium', at: 1_100 } }
    await $.state.set({ plugin: 'task-orchestrator', key: 'policy' } as const, 'balanced')
    await $.state.set({ plugin: 'task-orchestrator', key: 'enabled' } as const, true)
    await $.state.set({ plugin: 'task-orchestrator', key: 'ledger' } as const, [
      { ...task, id: 'E1-engine', role: 'investigator', objective: 'Read the engine', agentId: 'id-E1-engine', endedAt: 105_000 },
      { ...task, id: 'E2-panels', role: 'investigator', objective: 'Read the panels', agentId: 'id-E2-panels', endedAt: 90_000 },
      { ...task, id: 'agent-3', role: 'tester', objective: 'Test it', agentId: 'id-agent-3', startedAt: 238_000, endedAt: 550_000 },
    ])
    return next(e)
  })
}

test('the pane draws the screenshot of 2026-10-29: this session idle, ORCH BALANCED run S01 with three done agents, 3.7M tokens, 3/3 steps', { plugins: [{ name: 'task-orchestrator', register: finished }] }, async ($, on) => {
  const clock = mock.clock(on, { now: 1_000 })
  const listed = { value: [] as AgentInfo[] }
  engine(on, listed)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  for (const one of RUN) {
    await $.agent.spawn({ prompt: 'p', description: one.id, subagentType: `task-orchestrator:${one.role}` } as AgentSpawnInput)
    for (let i = 0; i < one.calls; i++) await $.tool.call({ tool: 'Bash', command: 'ls', agentId: `id-${one.id}` })
    await $.turn.complete({ agentId: `id-${one.id}`, reason: 'end_turn', answer: '', durationMs: one.ms, isAborted: false, turnId: `t-${one.id}`, usage: usage(one.tokens) })
  }
  listed.value = RUN.map(one => ({ id: `id-${one.id}`, type: `task-orchestrator:${one.role}`, description: one.id, status: 'completed', name: one.id, spawnedBy: 'task-orchestrator' }) as AgentInfo)
  await clock.advance(549_000)
  const ui = await mount($, 'desktop')
  // A desktop's pressable lays a Button of blanks over its words (TASK-0241): the words are read, the blanks are not.
  const nodes = (await ui.findAll({ type: 'Text' })).filter(one => !/^ +$/.test(one.text ?? ''))
  // The pane is read top to bottom with one cursor, so each part is found where it belongs:
  // a word that the SELECTED panel or the legend repeats cannot stand in for a part that is gone.
  // `seq` finds consecutive Texts (a string is exact, a RegExp is a test) at or after `from`.
  const seq = (from: number, want: (string | RegExp)[]) => {
    for (let at = from; at + want.length <= nodes.length; at++) {
      if (want.every((one, i) => (typeof one === 'string' ? nodes[at + i]?.text === one : one.test(nodes[at + i]?.text ?? '')))) return at
    }
    return -1
  }
  let cursor = 0
  const next = (label: string, want: (string | RegExp)[]) => {
    const at = seq(cursor, want)
    expect(at, `${label}: ${want.join(' | ')}`).toBeGreaterThan(-1)
    cursor = at + want.length
    return at
  }

  // The head: the title, then the running count.
  next('head', ['SESSIONS', '0 RUNNING'])

  // The KPI row: four blocks in order, each its label, its value and its unit or caption, adjacent.
  const progress = next('PROGRESS', ['PROGRESS', '100', ' %', '3/3 STEPS'])
  next('AGENTS', ['AGENTS', '3', '0 RUNNING'])
  const tokens = next('TOKENS', ['TOKENS', '3.7M', 'TOK'])
  const failed = next('FAILED', ['FAILED', '0'])
  for (const at of [progress, tokens, failed]) {
    expect(nodes[at]?.props).toMatchObject({ color: KEY.label, size: 'caption' })
    expect(nodes[at + 1]?.props).toMatchObject({ color: KEY.primary, size: 'title', tabular: true })
  }
  expect(nodes[progress + 2]?.props.color).toBe(KEY.label)
  expect(nodes[progress + 3]?.props.color).toBe(KEY.label)
  expect(nodes[tokens + 2]?.props.color).toBe(KEY.label)

  // The legend: a glyph and a word per state, in this order, as consecutive Texts in text-3.
  const legend = next('legend', ['●', ' RUNNING', '■', ' DONE', '◆', ' FAILED', '▲', ' BLOCKED', '□', ' QUEUED', '○', ' STOPPED'])
  for (let i = 1; i < 12; i += 2) expect(nodes[legend + i]?.props.color, `legend word ${nodes[legend + i]?.text}`).toBe(KEY.label)

  // The selected panel is this session by default: its state, its duration and its exact token count.
  next('selected', ['SELECTED', '⬢', 'THIS SESSION', 'THIS SESSION', 'STATE', '□', ' IDLE'])
  next('selected progress', ['PROGRESS', /^▰+$/, '3/3', ' STEPS', '· 100%'])
  next('selected totals', ['DURATION', '00:09:09', 'TOKENS', '3,667,200', ' TOK', 'CHILDREN', '1'])

  // The table: its head, then THIS SESSION, the S01 run and its three agents, each row's steps, time and tokens beside its state,
  // and an agent's calls and tokens under it. The fold toggle hangs under THIS SESSION's row.
  next('table head', ['SESSION', 'STATE', 'STEPS', 'TIME', 'TOK'])
  next('THIS SESSION row', ['THIS SESSION', '□', 'IDLE', '3/3', '9m09s', '3.7M', '▾ HIDE'])
  next('S01 row', ['S01 ·', 'ORCH BALANCED', '■', 'DONE', '3/3', '9m09s', '3.7M'])
  next('E1-engine row', [/^E1-engine · investigator/, '■', 'DONE', '1/1', '1m44s', '817k', /^\s+44 CALLS · 817k TOK$/])
  next('E2-panels row', [/^E2-panels · investigator/, '■', 'DONE', '1/1', '1m29s', '350.2k', /^\s+26 CALLS · 350\.2k TOK$/])
  next('agent-3 row', [/^agent-3 · tester/, '■', 'DONE', '1/1', '5m12s', '2.5M', /^\s+31 CALLS · 2\.5M TOK$/])
  // Nothing is drawn after the last agent's caption but the mod's version, a desktop's alone, and the resize handle's hover hint (ADR-0053).
  next('version', [/^AGENT-WATCH \d+\.\d+\.\d+$/])
  next('handle hint', ['DRAG ↕ TO SIZE'])
  expect(nodes.length).toBe(cursor)

  // The sunburst: the centre is this session's name, state, steps and duration; each sector carries its label and its steps.
  const source = String((await ui.find({ type: 'Svg' }))?.props.source)
  for (const centre of [/<text[^>]*>THIS SESSION<\/text>/, /<text[^>]*>□ IDLE<\/text>/, /<text[^>]*>3\/3<tspan[^>]*> STEPS<\/tspan><\/text>/, /<text[^>]*>00:09:09<\/text>/]) {
    expect(source).toMatch(centre)
  }
  expect(source).toMatch(/>S01<\/text><text[^>]*>3\/3<\/text>/)
  for (const agent of ['E1-engine', 'E2-panels', 'agent-3']) expect(source, agent).toMatch(new RegExp(`>${agent}</text><text[^>]*>1/1</text>`))
  expect((source.match(/>1\/1<\/text>/g) ?? []).length).toBe(3)
  await ui.unmount()
})

test('a desktop keeps the KPI row and the selected panel at any height and width: its pane scrolls, as it does for the chart', TREE, async ($, on) => {
  await populate($, on)
  // A wide default-height pane, as Compass's pane seats it under its board: the chart alone took these rows before.
  for (const [bodyRows, columns] of [[24, 120], [40, 100], [60, 160]] as const) {
    const ui = await mount($, 'desktop', { scroll: { offset: 0, bodyRows } }, columns)
    expect((await ui.findAll({ type: 'Text', text: /^PROGRESS$/ })).length).toBeGreaterThan(1)
    expect((await ui.findAll({ type: 'Text', text: /^SELECTED$/ })).length).toBeGreaterThan(0)
    await ui.unmount()
  }
})

test('a desktop prints the version under the table; a terminal does not', TREE, async ($, on) => {
  await populate($, on)
  expect(VERSION).toMatch(/^\d+\.\d+\.\d+$/)
  const desktop = await mount($, 'desktop')
  expect(await desktop.find({ text: `AGENT-WATCH ${VERSION}` })).toBeDefined()
  await desktop.unmount()
  const terminal = await mount($, 'terminal')
  expect(await terminal.find({ text: /^AGENT-WATCH / })).toBeUndefined()
  await terminal.unmount()
})

// Theme keys on a desktop (ADR-0071, after TASK-0241): every word the panel draws is a theme key the host resolves, so
// the panel follows the person's theme; no Button carries words, since a desktop draws a Button's label in its own colour.
/** Blanks: what a desktop's overlay Button holds over its words, figure spaces (U+2007), or plain spaces in a Text (TASK-0241). */
const BLANK = /^\u2007*$/
/** A pressable's words: the Button itself where its text is the words (the terminal), else the Text drawn just before it, which its blank Button lies over (a desktop). */
const wordsNodeAt = <T extends { type: string; text?: string }>(all: T[], at: number): T | undefined => {
  const button = all[at]
  if (button === undefined) return undefined
  if (!BLANK.test(button.text ?? '')) return button
  return all.slice(0, at).reverse().find(one => one.type === 'Text' && !BLANK.test(one.text ?? ''))
}

test('a desktop panel is painted in theme keys alone: no hex, no fill, dimColor only on the label role; no Button carries words', TREE, async ($, on) => {
  const KEYS = new Set<string>(Object.values(KEY))
  await populate($, on)
  const ui = await mount($, 'desktop')
  // A member selected: its row is the peak, and the selected panel has OPEN TRANSCRIPT.
  await ui.press({ key: 'row-id-Scan docs' })
  const tree = await ui.findAll({})
  const keys = tree.filter(one => one.type === 'Button').map(one => String(one.key))
  for (const key of ['row-id-Scan docs', 'toggle-list', 'transcript']) expect(keys, key).toContain(key)
  const all = await ui.findAll({ type: 'Text' })
  tree.forEach((button, at) => {
    if (button.type !== 'Button') return
    // No overlay Button carries words of its own, in `label` or in its text: a desktop draws them, a second copy over the words
    // (ghosting, seen live). The mod sets no `label`; the engine fills it from the one string child, the figure spaces.
    expect(String(button.props.label ?? ''), String(button.key)).toMatch(BLANK)
    expect(button.text, String(button.key)).toMatch(/^\u2007+$/)
    // Its words are the Text just before it, in a theme key.
    const shown = wordsNodeAt(tree, at)
    expect(shown?.type, String(button.key)).toBe('Text')
    expect(KEYS.has(String(shown?.props.color)), `${shown?.text} ${shown?.props.color}`).toBe(true)
  })
  expect((await ui.find({ type: 'Text', text: '▾ HIDE' }))?.props.color).toBe(KEY.body)
  expect((await ui.find({ type: 'Text', text: 'OPEN TRANSCRIPT' }))?.props.color).toBe(KEY.primary)
  // Every Text the panel sets a colour on, its words and not a meter's empty segments (`▱`, a line drawn in glyphs), is a theme key.
  const coloured = all.filter(one => one.props.color !== undefined && !/^[▱│─]+$/.test(one.text ?? ''))
  expect(coloured.length).toBeGreaterThan(30)
  for (const one of coloured) expect(KEYS.has(String(one.props.color)), `${JSON.stringify(one.text)} ${one.props.color}`).toBe(true)
  // dimColor only where the label role sets it.
  for (const one of all.filter(t => t.props.dimColor !== undefined)) expect(one.props.color, JSON.stringify(one.text)).toBe(KEY.label)
  // No fill anywhere, and the sunburst draws in currentColor alone.
  expect((await ui.findAll({ type: 'Box' })).filter(one => one.props.backgroundColor !== undefined).length).toBe(0)
  const source = String((await ui.find({ type: 'Svg' }))?.props.source)
  expect(source).toContain('currentColor')
  expect(source).not.toMatch(/#[0-9a-fA-F]{3,8}\b/)
  await ui.unmount()
})

// Pressable overlays (TASK-0252): a desktop truncates a native Button's label that is wider than its box and paints
// its own `…` at the cut, over the words the overlay lies on (seen live 2026-11-07: `HIDE` and `SHOW 17` with a dot
// through them). Every overlay's blank is no longer than the words it lies over, and its Button sits in a Box that
// does not shrink, so the desktop never cuts the blank: what passes the words is clipped instead.
type DrawnNode = { type?: string; key?: unknown; props?: Record<string, unknown>; children?: unknown }
const kidsOf = (node: unknown): unknown[] => {
  if (node === null || typeof node !== 'object') return []
  const c = (node as DrawnNode).children ?? (node as DrawnNode).props?.children
  return c === undefined || c === null ? [] : Array.isArray(c) ? c.flat(Infinity) : [c]
}
const textOf = (node: unknown): string =>
  typeof node === 'string' ? node : typeof node === 'number' ? String(node) : kidsOf(node).map(textOf).join('')
const keyOf = (node: unknown) => String((node as DrawnNode).key ?? (node as DrawnNode).props?.key ?? '')
/** Each desktop overlay in a drawn tree: its blank Button, the Box holding that Button, and the words drawn before the overlay. */
const overlaysOf = (root: unknown) => {
  const found: { key: string; blank: string; words: string; holder: DrawnNode | undefined }[] = []
  const buttonIn = (node: unknown, parent: unknown): { button: unknown; parent: unknown } | undefined => {
    if ((node as DrawnNode)?.type === 'Button') return { button: node, parent }
    for (const kid of kidsOf(node)) {
      const hit = buttonIn(kid, node)
      if (hit) return hit
    }
  }
  const walk = (node: unknown) => {
    const kids = kidsOf(node)
    kids.forEach((kid, at) => {
      const k = kid as DrawnNode
      if (k?.type === 'Box' && k.props?.position === 'absolute') {
        const hit = buttonIn(kid, undefined)
        if (hit && /^ +$/.test(textOf(hit.button))) {
          found.push({ key: keyOf(hit.button), blank: textOf(hit.button), words: kids.slice(0, at).map(textOf).join(''), holder: hit.parent as DrawnNode | undefined })
        }
      }
      walk(kid)
    })
  }
  walk(root)
  return found
}
const expectOverlaysFit = (overlays: ReturnType<typeof overlaysOf>) => {
  expect(overlays.length).toBeGreaterThan(0)
  for (const one of overlays) {
    expect(Array.from(one.blank).length, `${one.key}: blank of ${Array.from(one.blank).length} over ${JSON.stringify(one.words)}`).toBeLessThanOrEqual(Array.from(one.words).length)
  }
  for (const one of overlays) {
    expect(one.holder?.type, `${one.key}: the Button's holder`).toBe('Box')
    expect(one.holder?.props?.flexShrink, `${one.key}: the Button's holder does not shrink`).toBe(0)
  }
}

test('a desktop\'s pressable overlay is never longer than the words it lies over: HIDE, SHOW, a cut row name, OPEN TRANSCRIPT', TREE, async ($, on) => {
  await populate($, on)
  for (const columns of [80, 52]) {
    const ui = await mount($, 'desktop', TALL, columns)
    await ui.press({ key: 'row-id-Scan docs' })
    const open = overlaysOf(await ui.drawn())
    const keys = open.map(one => one.key)
    for (const key of ['toggle-list', 'transcript', 'row-id-Scan docs']) expect(keys, key).toContain(key)
    expect(open.find(one => one.key === 'toggle-list')?.words).toBe('▾ HIDE')
    expectOverlaysFit(open)
    await ui.press({ key: 'toggle-list' })
    const folded = overlaysOf(await ui.drawn())
    expect(folded.find(one => one.key === 'toggle-list')?.words).toMatch(/^▸ SHOW \d+/)
    expectOverlaysFit(folded)
    // Back as it was: the list open and nothing selected (pressing the selected row clears it), for the next width.
    await ui.press({ key: 'toggle-list' })
    await ui.press({ key: 'row-id-Scan docs' })
    await ui.unmount()
  }
})

// S019.T023: each agent's model and estimated cost, and the session's total at the top.
test('the KPI row has a COST block: the estimate in dollars, caption est.; — while nothing spent could be priced', TREE, async ($, on) => {
  await populate($, on)
  for (const surface of SURFACES) {
    const ui = await mount($, surface)
    const texts = await ui.findAll({ type: 'Text' })
    // The fixture's one turn ran on m1, which the table does not know: —, never $0.
    const at = texts.findIndex((one, i) => /^COST$/.test(one.text ?? '') && texts[i + 1]?.text === '—')
    expect(at, surface).toBeGreaterThan(-1)
    expect(texts[at + 1]?.props).toMatchObject({ size: 'title', tabular: true })
    expect(texts[at + 2]?.text).toBe('EST.')
    expect(texts.some(one => one.text === '$0.00')).toBe(false)
    await ui.unmount()
  }
})

test("the COST block totals every priced turn, the main loop's own included, + when part was unpriced", TREE, async ($, on) => {
  await priced($, on)
  const ui = await mount($, 'terminal')
  const texts = await ui.findAll({ type: 'Text' })
  const at = texts.findIndex((one, i) => /^COST$/.test(one.text ?? '') && texts[i + 1]?.text === '$17.40+')
  expect(at).toBeGreaterThan(-1)
  expect(texts[at + 2]?.text).toBe('EST.')
  await ui.unmount()
})

test('MODEL and COST columns: both from 90 columns, COST alone from 81, neither at 80 or 60', () => {
  // A frame is four cells narrower than the pane.
  expect(tableColumns(56)).toEqual({ hasModel: false, hasCost: false })
  expect(tableColumns(76)).toEqual({ hasModel: false, hasCost: false })
  expect(tableColumns(77)).toEqual({ hasModel: false, hasCost: true })
  expect(tableColumns(85)).toEqual({ hasModel: false, hasCost: true })
  expect(tableColumns(86)).toEqual({ hasModel: true, hasCost: true })
})

test("the table shows each row's model and cost when wide; an unpriced or unrun row shows —; narrow, the columns go", TREE, async ($, on) => {
  await priced($, on)
  for (const surface of SURFACES) {
    const wide = await mount($, surface, TALL, 100)
    const texts = (await wide.findAll({ type: 'Text' })).map(one => one.text ?? '')
    // The head, and the table's own MODEL beside the selected panel's.
    expect(texts.filter(one => one === 'MODEL').length, surface).toBe(2)
    expect(texts.filter(one => one === 'COST').length, surface).toBe(3)
    // Scan docs ran on Opus 5.5; this session's row is the whole: $17 + $0.40, and review:tests unpriced.
    expect(texts, surface).toContain('opus5.5')
    expect(texts, surface).toContain('$17.00')
    expect(texts, surface).toContain('$17.40+')
    // review:tests (m1) and the queued T3 (no agent, no split) both show —.
    expect(texts.filter(one => one === '—').length, surface).toBeGreaterThanOrEqual(3)
    expect(texts, surface).not.toContain('$0.00')
    // A name keeps its width: the Workflow agent's whole name is drawn.
    expect(texts.some(one => /^Explore · review:tests$/.test(one)), surface).toBe(true)
    await wide.unmount()
    for (const columns of [80, 60]) {
      const narrow = await mount($, surface, TALL, columns)
      const shown = (await narrow.findAll({ type: 'Text' })).map(one => one.text ?? '')
      // Only the selected panel's MODEL and the KPI's and selected panel's COST are left.
      expect(shown.filter(one => one === 'MODEL').length, `${surface} ${columns}`).toBe(1)
      expect(shown.filter(one => one === 'COST').length, `${surface} ${columns}`).toBe(2)
      expect(shown, `${surface} ${columns}`).not.toContain('$17.00')
      await narrow.unmount()
    }
  }
})

test('the selected panel shows the model and the cost; an unpriced model shows —', TREE, async ($, on) => {
  await priced($, on)
  for (const surface of SURFACES) {
    const ui = await mount($, surface)
    const near = async (title: string) => {
      const texts = await ui.findAll({ type: 'Text' })
      // The selected panel's, the last one drawn: the KPI row's COST comes first.
      const at = texts.map(one => one.text).lastIndexOf(title)
      return texts.slice(at + 1, at + 3).map(one => one.text)
    }
    // This session by default: the main loop's model and the whole session's cost.
    expect(await near('MODEL'), surface).toEqual(['opus5.5', expect.anything()])
    await ui.press({ key: 'row-id-Scan docs' })
    expect((await near('MODEL'))[0], surface).toBe('opus5.5')
    expect((await ui.findAll({ type: 'Text' })).filter(one => one.text === '$17.00').length, surface).toBeGreaterThanOrEqual(1)
    expect((await ui.findAll({ type: 'Text', text: /^ EST\.$/ })).length, surface).toBeGreaterThanOrEqual(1)
    await ui.press({ key: 'row-id-Scan docs' })
    await ui.press({ key: 'row-id-review:tests' })
    expect((await near('MODEL'))[0], surface).toBe('m1')
    expect((await near('COST')).slice(0, 1), surface).toContain('—')
    await ui.press({ key: 'row-id-review:tests' })
    await ui.unmount()
  }
})

test('/agent-watch cost prints the cost line and the agents line, ready to paste into a brief', TREE, async ($, on) => {
  await priced($, on)
  const { text } = (await $.command.run({ command: 'agent-watch', args: 'cost' } as never)) as { text: string }
  const [cost, agents, ...rest] = text.split('\n')
  expect(rest).toEqual([])
  // Scan docs' $17 and the main loop's $0.40, all on Opus 5.5; review:tests' 1.2k tokens on m1 are unpriced.
  expect(cost).toMatch(/^\*\*Cost\*\*: \$17\.40 est\. · 3\.1M tok · opus-5-5 \$17\.40 · 1\.2k tok unpriced · list prices \d{4}-\d{2}-\d{2}$/)
  expect(agents).toMatch(/^\*\*Agents\*\*: Explore 3 runs · 1 ok 1 failed 1 running · 3M tok · \$17\.00\+ · m ×1, m1 ×1, opus-5-5 ×1 · \d+s; builder 1 run · 1 running · 0 tok · \$— · m \(req sonnet-5-5\) · \d+s$/)
})

test('the cost tool answers the same two lines and the session id, for brief_cost.py to record (ADR-0078)', TREE, async ($, on) => {
  const registered: string[] = []
  on('tool.register', (_, e) => {
    registered.push(e.name)
    return { value: { tool: `mcp__agent-watch__${e.name}` } }
  })
  on('session.id', () => ({ value: 'sess-A' }))
  await priced($, on)
  expect(registered).toContain('cost')
  const { text } = (await $.command.run({ command: 'agent-watch', args: 'cost' } as never)) as { text: string }
  const ran = (await $.tool.call({ tool: 'mcp__agent-watch__cost' } as never)) as { result: string }
  expect(ran.result).toBe(`${text}\nSession: sess-A`)
})

test('AGENT TYPES is folded to its toggle; a press lists one line per type, in the row budget', TREE, async ($, on) => {
  await priced($, on)
  for (const surface of SURFACES) {
    const ui = await mount($, surface)
    expect((await ui.find({ text: /^▸ AGENT TYPES · 2$/ }))?.text, surface).toBeDefined()
    expect(await ui.find({ text: /Explore 3 runs/ }), surface).toBeUndefined()
    await ui.press({ key: 'toggle-types' })
    expect((await ui.find({ text: /^▾ AGENT TYPES$/ }))?.text, surface).toBeDefined()
    expect((await ui.find({ text: /^  Explore 3 runs · 1 ok 1 failed 1 running · 3M tok · \$17\.00\+/ }))?.text, surface).toBeDefined()
    expect((await ui.find({ text: /^  builder 1 run · 1 running/ }))?.text, surface).toBeDefined()
    await ui.press({ key: 'toggle-types' })
    await ui.unmount()
  }
  // Two rows folded (margin, toggle); open, one more per type; none without an agent.
  expect([typesRows(0, true), typesRows(2, true), typesRows(2, false), typesRows(9, false)]).toEqual([0, 2, 4, 9])
})

test("the selected panel's State row never wraps: at 60 columns the worst case drops EST., then MODEL", () => {
  // 60 columns: a 56-cell body, 52 inside the panel. CANCELLED, haiku5.5 and $17.40+ EST. come to 53.
  expect(stateRowFields(56, 'CANCELLED', 'haiku5.5', '$17.40+')).toEqual({ hasModel: true, hasEst: false })
  expect(stateRowFields(116, 'CANCELLED', 'haiku5.5', '$17.40+')).toEqual({ hasModel: true, hasEst: true })
  expect(stateRowFields(46, 'CANCELLED', 'haiku5.5', '$17.40+')).toEqual({ hasModel: false, hasEst: false })
  for (const body of [18, 30, 46, 56, 76]) {
    const { hasModel, hasEst } = stateRowFields(body, 'CANCELLED', 'haiku5.5', '$17.40+')
    const cells = 5 + 1 + 1 + 1 + 10 + (hasModel ? 2 + 5 + 1 + 8 : 0) + 2 + 4 + 1 + 7 + (hasEst ? 5 : 0)
    if (hasModel || hasEst) expect(cells <= body - 4, String(body)).toBe(true)
  }
})

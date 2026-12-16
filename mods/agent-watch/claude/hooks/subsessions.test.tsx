import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, EngineInterface } from 'claude-code'

import { OWNER, ROOT, answered, engine, listText, populate, populateFamily } from '../preview/fixtures'
import type { Started } from '../preview/fixtures'
import { LIVE_MS, START_DELAY_MS, TICK_MS } from './follow'
import { VERSION } from './panel'

// ADR-0076 on the surfaces: the Sessions panel's totals, table rows and chart, and the band.

const PANE = { plugin: 'agent-watch', component: 'Pane', requestId: 'agent-watch', props: { title: 'Agents', isFocused: false, bodyColumns: 100, placement: 'dock', scroll: { offset: 0, bodyRows: 90 }, view: {} } } as const
const BAND = { plugin: 'agent-watch', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: true, maxRows: 10, bodyColumns: 80, scroll: { offset: 0, bodyRows: 9 } } } as const
const SURFACES = ['terminal', 'desktop'] as const

const texts = async (ui: { findAll: (query: object) => Promise<{ text?: string }[]> }) => (await ui.findAll({ type: 'Text' })).map(one => one.text ?? '')

test('with sessions below, the KPI row counts the whole family and names this session\'s own share; without any it reads as 0.15.1 did', async ($, on) => {
  await populateFamily($, on)
  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface } as never)
    const all = await texts(ui)
    // 3 own agents and 8 below: 11 Explore, 1 builder; the family's tokens 10.25k and the 1.2k of this session.
    expect(all).toContain('11.4k')
    expect(all).toContain('OWN 1.2K')
    expect(all).toContain('$16.20+')
    expect(all).toContain('OWN —')
    expect(all).toContain('12')
    // This session's centre: its three steps and what is below.
    expect(all).toContain('6 RUNNING')
    await ui.unmount()
  }
})

test("FAILED in the KPI row counts a failed sub-session, as the chart's red arc does", async ($, on) => {
  await populateFamily($, on, OWNER.map(one => (one.host === 'local_lexer' ? { ...one, state: 'failed' } : one)))
  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface } as never)
    const all = await texts(ui)
    // The block reads its label, its value: the fixture's own tree has one failed agent (the Workflow's), the lexer session makes two.
    const at = all.findIndex(text => /^failed$/i.test(text))
    expect(at).toBeGreaterThanOrEqual(0)
    expect([all[at - 1], all[at + 1]].includes('2'), all.slice(at - 2, at + 3).join('|')).toBe(true)
    expect(all).toContain('FAILED')
    await ui.unmount()
  }
})

test('a frame with no sub-session draws the TOK and est. captions and no family rows (the app unavailable)', async ($, on) => {
  on('ui.log', () => ({ value: undefined }))
  await populate($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  const all = await texts(ui)
  expect(all).toContain('TOK')
  expect(all.some(text => /^OWN/.test(text))).toBe(false)
  expect(all).toContain('3 RUNNING')
  expect(all.some(text => /S\d\d/.test(text))).toBe(true)
  expect(all).not.toContain('Build the compiler')
  await ui.unmount()
})

test("the table lists each sub-session under the one that started it, with its state word, steps, tokens and cost", async ($, on) => {
  await populateFamily($, on)
  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface } as never)
    const all = await texts(ui)
    const order = ['Build the compiler', 'Write the lexer', 'Write the parser', 'Test the parser', 'Review the compiler', 'Document the compiler'].map(name => all.indexOf(name))
    expect(order.every(at => at >= 0)).toBe(true)
    // Depth-first: the tests session follows its parser, which follows its builder; the builder's subtree sits together.
    const at = (name: string) => all.indexOf(name)
    expect(at('Test the parser')).toBeGreaterThan(at('Write the parser'))
    expect(at('Write the parser')).toBeGreaterThan(at('Build the compiler'))
    expect(all).toContain('NEEDS YOU')
    expect(all).toContain('DONE')
    expect(all).toContain('$3.30')
    await ui.unmount()
  }
})

test("selecting a started session or its row opens no transcript of another session's agent", async ($, on) => {
  await populateFamily($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  for (const key of ['row-local_parser', 'row-local_tests', 'row-local_build']) {
    await ui.press({ key })
    const all = await texts(ui)
    expect(all.some(text => /OPEN TRANSCRIPT|CLOSE TRANSCRIPT/.test(text)), key).toBe(false)
    expect(all).toContain('SELECTED')
  }
  await ui.unmount()
})

test('the control: a subagent of this session still opens its transcript from its row', async ($, on) => {
  on('ui.log', () => ({ value: undefined }))
  await populate($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  await ui.press({ key: 'row-id-Scan docs' })
  expect((await texts(ui)).some(text => /OPEN TRANSCRIPT/.test(text))).toBe(true)
  await ui.unmount()
})

test("AGENT TYPES counts the agents of the sessions below too", async ($, on) => {
  await populateFamily($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  await ui.press({ key: 'toggle-types' })
  expect((await texts(ui)).some(text => /Explore 11 runs/.test(text))).toBe(true)
  await ui.unmount()
})

test('the chart draws every sub-session inside its parent: the Svg names each one and a terminal Raster is a whole grid', async ($, on) => {
  await populateFamily($, on)
  const desktop = await $.ui.mount({ ...PANE, surface: 'desktop' } as never)
  const source = String((await desktop.find({ type: 'Svg' }))?.props.source)
  expect(source).toMatch(/^<svg /)
  expect(source).not.toMatch(/#[0-9a-fA-F]{6}/)
  expect(String((await desktop.find({ type: 'Svg' }))?.props.alt)).toMatch(/8 sessions/)
  // Each sub-session is a titled sector.
  for (const name of ['BUILD THE COMPILER', 'TEST THE PARSER', 'DOCUMENT THE COMPILER']) expect(source).toContain(name)
  expect((await texts(desktop)).join(' ')).toContain(`AGENT-WATCH ${VERSION}`)
  await desktop.unmount()
  const terminal = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  const raster = await terminal.find({ type: 'Raster' })
  expect(atob(String(raster?.props.cells)).length).toBe(Number(raster?.props.columns) * Number(raster?.props.rows) * 12)
  await terminal.unmount()
})

test('the version line says 0.16.0', () => {
  expect(VERSION).toBe('0.16.0')
})

// ---- the band ---------------------------------------------------------------------------

const planned = async ($: EngineInterface, done: number, total: number) =>
  $.tool.call({ tool: 'mcp__ccd_turn__update_plan', items: Array.from({ length: total }, (_, i) => ({ content: `Step ${i + 1}`, status: i < done ? 'completed' : 'pending' })) } as never)

const solo = (state: string): Started => ({ host: 'local_solo', by: ROOT, title: 'Solo', state, isLive: state === 'working', usd: 0, agents: [] })

test('the band counts what the centre counts, and is never ALL DONE while a sub-session works: it says how many run', async ($, on) => {
  const clock = mock.clock(on, { now: 10_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  const family: { value: Started[] } = { value: [solo('working')] }
  mock.store(on, {})
  on('ui.log', () => ({ value: undefined }))
  on('mcp.call', () => ({ value: answered(listText(family.value)) }) as never)
  engine(on, { value: [] as AgentInfo[] })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await planned($, 3, 3)
  await clock.advance(START_DELAY_MS + TICK_MS)
  let band = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await texts(band)).some(text => /ALL DONE/.test(text))).toBe(false)
  expect((await texts(band)).some(text => /1 SUB-SESSION RUNNING/.test(text))).toBe(true)
  await band.unmount()
  const pane = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  expect(await texts(pane)).toContain('3/3 STEPS')
  await pane.unmount()

  // It idles: the next question finds none working, and the band is done.
  family.value = [solo('idle')]
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 't1' })
  await clock.advance(TICK_MS * 2)
  band = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await texts(band)).some(text => /ALL DONE/.test(text))).toBe(true)
  expect((await texts(band)).some(text => /SUB-SESSION/.test(text))).toBe(false)
  await band.unmount()
})

test("the band and the pane's centre count the same steps with sessions below", async ($, on) => {
  const { clock } = await populateFamily($, on)
  await planned($, 1, 2)
  await clock.advance(TICK_MS)
  const pane = await $.ui.mount({ ...PANE, surface: 'terminal' } as never)
  const steps = (await texts(pane)).find(text => /^\d+\/\d+ STEPS$/.test(text))!
  await pane.unmount()
  const band = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect(await texts(band)).toContain(steps.replace(' STEPS', ''))
  await band.unmount()
  expect(LIVE_MS).toBeGreaterThan(TICK_MS)
})

test('the band with a sub-session running and no task list of its own says so, instead of nothing', async ($, on) => {
  const clock = mock.clock(on, { now: 10_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  mock.store(on, {})
  on('ui.log', () => ({ value: undefined }))
  on('mcp.call', () => ({ value: answered(listText([solo('working'), { ...solo('working'), host: 'local_two', title: 'Two' }])) }) as never)
  engine(on, { value: [] as AgentInfo[] })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + TICK_MS)
  const band = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await texts(band)).some(text => /2 SUB-SESSIONS RUNNING/.test(text))).toBe(true)
  await band.unmount()
})

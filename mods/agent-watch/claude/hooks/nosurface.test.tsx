import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput, On } from 'claude-code'

import { TREE } from '../preview/fixtures'

// S019.T042: with no surface attached, `$.ui.open` and `$.ui.view` reject with `no-surface`. A press on the band,
// and the session's start, must reach the host as nothing: no rejection, no error line in the transcript. The kit
// fails the file ("the file ran to its end: a rejection nothing handled") on any rejection the mod leaves floating,
// so this file fails with the `void $.ui.open(...)` of 0.15.0.

const NO_SURFACE = 'no-surface: no surface is attached ($.session.surfaces() is empty)'
const BAND = { plugin: 'agent-watch', component: 'AbovePrompt', props: { hasSurvey: false, isCollapsed: false, isWorking: true, maxRows: 10, bodyColumns: 200, scroll: { offset: 0, bodyRows: 9 }, view: {} } } as const

/** The engine beneath the mod, with no surface: every open and view rejects, and each is counted. */
const engine = (on: On, listed: { value: AgentInfo[] }) => {
  const asked = { opens: 0, views: 0 }
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('ui.open', () => {
    asked.opens++
    return { deny: NO_SURFACE }
  })
  on('ui.view', () => {
    asked.views++
    return { deny: NO_SURFACE } as never
  })
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('agent.list', () => ({ value: listed.value }))
  on('agent.spawn', (_, e) => ({ model: 'm', agentId: `id-${e.description}` }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('turn.start', () => ({ turnId: 't' }))
  return asked
}

/** Lets every press's floating promise settle inside the test, so the kit sees a rejection before the file ends. */
const settle = async () => {
  // The module's own globals are not typed; the test runtime's timer is there.
  const { setTimeout } = globalThis as unknown as { setTimeout: (run: () => void, ms: number) => void }
  for (let i = 0; i < 20; i++) await new Promise<void>(resolve => setTimeout(resolve, 0))
}

test('with no surface, the session starts and every band button is pressed with no rejection left to the host', TREE, async ($, on) => {
  mock.clock(on, { now: 1_000 })
  const listed = { value: [] as AgentInfo[] }
  const asked = engine(on, listed)

  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  await settle()
  expect(asked.opens, 'session.start asks for the pane').toBeGreaterThan(0)

  await $.agent.spawn({ prompt: 'p', description: 'Scan docs', subagentType: 'Explore' } as AgentSpawnInput)
  listed.value = [{ id: 'id-Scan docs', type: 'Explore', description: 'Scan docs', status: 'running' } as AgentInfo]

  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...BAND, surface })
    const keys = (await ui.findAll({ type: 'Button' })).map(button => button.key).filter((key): key is string => key !== undefined)
    // The run's ORCH label, its step and queue, and the glyph of the agent outside the run.
    expect(keys).toEqual(expect.arrayContaining(['band-orch', 'band-step', 'band-queue', 'band-agent-id-Scan docs']))
    const before = { ...asked }
    for (const key of keys) await ui.press({ key })
    await settle()
    expect(asked.opens, `${surface}: the band's presses ask for the pane`).toBeGreaterThan(before.opens)
    expect(asked.views, `${surface}: a glyph asks for its transcript`).toBeGreaterThan(before.views)
    await ui.unmount()
  }
})

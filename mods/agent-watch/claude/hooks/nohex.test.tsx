import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput } from 'claude-code'

import { engine, populate, priced, TREE } from '../preview/fixtures'

// ADR-0071: the mod paints with the host's theme keys and nothing else. This walks every tree its panes, its band
// and its command outputs draw, on the terminal and the desktop, and fails on a six-digit hex colour, on a fill
// (`backgroundColor`) and on a `dimColor` that is not the label role's. It reads no colour table of the mod's own,
// so it holds for any module that draws the trees.

const HEX = /#[0-9a-fA-F]{6}/
const PANE = { plugin: 'agent-watch', component: 'Pane', requestId: 'agent-watch', props: { title: 'Agents', isFocused: false, bodyColumns: 80, placement: 'dock', scroll: { offset: 0, bodyRows: 90 }, view: {} } } as const
const BAND = { plugin: 'agent-watch', component: 'AbovePrompt', props: { hasSurvey: false, isWorking: true, maxRows: 10, bodyColumns: 80, scroll: { offset: 0, bodyRows: 9 } } } as const
const OUTPUT = (text: string) => ({ plugin: 'agent-watch', component: 'CommandOutput', props: { command: 'agent-watch', args: '', text, isErrored: false } }) as const
const SURFACES = ['terminal', 'desktop'] as const

type Node = { type?: string; props?: Record<string, unknown>; children?: unknown }

/** Every Text, Box and Svg a drawn tree holds, with what is wrong with its colour (empty when nothing is). */
const faults = (drawn: unknown): string[] => {
  const found: string[] = []
  const walk = (node: unknown) => {
    if (node === null || typeof node !== 'object') return
    if (Array.isArray(node)) return void node.forEach(walk)
    const one = node as Node
    const props = one.props ?? {}
    for (const [name, value] of Object.entries(props)) if (typeof value === 'string' && HEX.test(value)) found.push(`${one.type}.${name} holds ${value.match(HEX)![0]}`)
    if (props.backgroundColor !== undefined) found.push(`${one.type} has a fill`)
    if (props.dimColor !== undefined && props.color !== 'subtle') found.push(`${one.type} is dimmed in ${String(props.color)}`)
    walk(one.children)
  }
  walk(drawn)
  return found
}

const expectClean = async (ui: { drawn: () => Promise<unknown> }, what: string) => {
  const drawn = await ui.drawn()
  expect(JSON.stringify(drawn), `${what}: a six-digit hex in the drawn tree`).not.toMatch(HEX)
  expect(faults(drawn), what).toEqual([])
}

test('no pane the mod draws holds a hex colour or a fill, on the terminal and the desktop, folded or selected', TREE, async ($, on) => {
  await populate($, on)
  for (const surface of SURFACES) {
    for (const [columns, rows] of [[80, 90], [60, 24], [120, 40]] as const) {
      const ui = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, bodyColumns: columns, scroll: { offset: 0, bodyRows: rows } } })
      await expectClean(ui, `${surface} ${columns}x${rows}`)
      await ui.unmount()
    }
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'row-id-Scan docs' })
    await expectClean(ui, `${surface}, a member selected`)
    await ui.press({ key: 'toggle-list' })
    await expectClean(ui, `${surface}, the list folded`)
    await ui.press({ key: 'toggle-list' })
    await ui.unmount()
  }
})

test('no priced pane holds a hex colour or a fill either (the COST column, the AGENT TYPES section)', TREE, async ($, on) => {
  await priced($, on)
  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, bodyColumns: 120 } })
    await ui.press({ key: 'toggle-types' })
    await expectClean(ui, `${surface} priced, types open`)
    await ui.unmount()
  }
})

test('the sunburst Svg the desktop draws holds no hex colour and names no colour but currentColor', TREE, async ($, on) => {
  await populate($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  const source = String((await ui.find({ type: 'Svg' }))?.props.source)
  expect(source.length).toBeGreaterThan(500)
  expect(source).not.toMatch(HEX)
  expect(source).not.toMatch(/#[0-9a-fA-F]{3,8}\b/)
  expect(source).toContain('currentColor')
  await ui.unmount()
})

test('the command output and the band hold no hex colour or fill', async ($, on) => {
  const clock = mock.clock(on, { now: 1_000 })
  const listed = { value: [] as AgentInfo[] }
  engine(on, listed)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  await $.tool.call({ tool: 'mcp__ccd_turn__update_plan', items: [{ content: 'Write the model', status: 'completed' }, { content: 'Draw the band', status: 'in_progress' }] } as never)
  await $.agent.spawn({ prompt: 'look', description: 'Find hooks', subagentType: 'Explore' } as AgentSpawnInput)
  listed.value = [{ id: 'id-Find hooks', type: 'Explore', description: 'Find hooks', status: 'running' }]
  await clock.advance(1_000)
  const { text } = (await $.command.run({ command: 'agent-watch', args: '' } as never)) as { text: string }
  for (const surface of SURFACES) {
    const output = await $.ui.mount({ ...OUTPUT(text), surface })
    expect(await output.find({ text: /AGENTS/ }), `${surface} output`).toBeDefined()
    await expectClean(output, `${surface} command output`)
    await output.unmount()
    const band = await $.ui.mount({ ...BAND, surface })
    expect(await band.find({ text: /STEPS/ }), `${surface} band`).toBeDefined()
    await expectClean(band, `${surface} band`)
    await band.unmount()
  }
})

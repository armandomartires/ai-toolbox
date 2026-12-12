import { expect, mock, test } from 'claude-code/testing'

import { engine } from '../preview/fixtures'

// The mod paints with the host's theme keys and never a hex colour (ADR-0071): every node its panes and command
// outputs draw, on a terminal and a desktop, is walked for a six-digit hex anywhere in its props.

const HEX = /#[0-9a-fA-F]{6}/

const GOALS = `# Project

## Sprint 1 — Setup
- [x] Scaffold the mod

## Sprint 2 — Timeline
Goal: Show sprints as rails
Dates: 2026-10-26 → 2026-11-06
- [>] Draw the rails
  One color per status
- [ ] Hover cards
- [?] Parse sprints
- [!] Terminal check

## Sprint 3 — Sharing
- [ ] Publish

## Sprint 4 — Later
- [-] Parked
`

const PANE = {
  plugin: 'task-compass',
  component: 'Pane',
  requestId: 'task-compass',
  props: { title: 'Compass', isFocused: false, bodyColumns: 48, placement: 'dock', scroll: { offset: 0, bodyRows: 40 }, view: {} },
} as const

const OUTPUT = (command: string, text: string) =>
  ({ plugin: 'task-compass', component: 'CommandOutput', requestId: 'task-compass', props: { command, args: '', text, isErrored: false } }) as const

/** Every colour-bearing prop in a drawn tree, as text, so a hex anywhere in it shows. */
const painted = (tree: { type: string; props: Record<string, unknown> }[]) =>
  tree.flatMap(one => (HEX.test(JSON.stringify(one.props)) ? [`${one.type} ${JSON.stringify(one.props)}`] : []))

for (const surface of ['terminal', 'desktop'] as const) {
  test(`no six-digit hex colour in the pane, an open card or the command outputs (${surface})`, async ($, on) => {
    mock.clock(on, { now: 1_000 })
    mock.store(on)
    engine(on, GOALS)
    await $.session.start({ cwd: '/p', surface, isInteractive: true })
    await $.tool.call({
      tool: 'mcp__ccd_turn__update_plan',
      items: [
        { content: 'Write the model', status: 'completed' },
        { content: 'Render the dots', status: 'in_progress' },
      ],
    } as never)
    const compass = ((await $.command.run({ command: 'compass', args: '' } as never)) as { text: string }).text
    const goals = ((await $.command.run({ command: 'goals', args: '' } as never)) as { text: string }).text

    const pane = await $.ui.mount({ ...PANE, surface })
    expect((await pane.findAll({})).length).toBeGreaterThan(20)
    expect(painted(await pane.findAll({}))).toEqual([])
    // A story's card open, and the way scrolled off the current sprint.
    await pane.press({ key: 'st2.1' })
    expect(await pane.find({ text: /· One color per/ })).toBeDefined()
    expect(painted(await pane.findAll({}))).toEqual([])
    await pane.unmount()

    for (const out of [OUTPUT('compass', compass), OUTPUT('goals', goals)]) {
      const ui = await $.ui.mount({ ...out, surface })
      expect((await ui.findAll({})).length).toBeGreaterThan(3)
      expect(painted(await ui.findAll({}))).toEqual([])
      await ui.unmount()
    }
  })
}

test('the check itself catches a hex colour', () => {
  expect(painted([{ type: 'Text', props: { color: '#22d3ee' } }]).length).toBe(1)
  expect(painted([{ type: 'Svg', props: { source: '<rect fill="#a1b2c3"/>' } }]).length).toBe(1)
  expect(painted([{ type: 'Text', props: { color: 'suggestion' } }]).length).toBe(0)
})

/** Blanks: what a desktop's overlay Button holds over its words (TASK-0241). */
const BLANK = /^\u2007*$/

test('on a desktop no Button carries words, and every word is painted with a theme key', async ($, on) => {
  mock.clock(on, { now: 1_000 })
  mock.store(on)
  engine(on, GOALS)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  await $.tool.call({
    tool: 'mcp__ccd_turn__update_plan',
    items: [
      { content: 'Write the model', status: 'completed' },
      { content: 'Render the dots', status: 'in_progress' },
    ],
  } as never)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  // Scrolled off the current sprint, so PREV, NEXT and the way back are all drawn; a story's card open.
  await ui.press({ key: 'later' })
  await ui.press({ key: 'st3.1' })

  const tree = await ui.findAll({})
  const keys = tree.filter(one => one.type === 'Button').map(one => String(one.key))
  for (const key of ['earlier', 'current', 's3', 'st3.1', 'fold-s3']) expect(keys, key).toContain(key)
  for (const button of tree.filter(one => one.type === 'Button')) {
    // No overlay Button carries words of its own, in `label` or in its text: a desktop draws them, a second copy over the words
    // (ghosting, seen live). The mod sets no `label`; the engine fills it from the one string child, the blanks.
    expect(String(button.props.label ?? ''), String(button.key)).toMatch(BLANK)
    expect(button.text, String(button.key)).toMatch(/^\u2007+$/)
  }
  // The words the person presses, in their roles: PREV and the way back in body, HIDE in the control role (body).
  expect((await ui.find({ type: 'Text', text: /^↺ / }))?.props).toMatchObject({ color: 'inactive' })
  expect((await ui.find({ type: 'Text', text: /PREV/ }))?.props).toMatchObject({ color: 'inactive' })
  expect((await ui.find({ type: 'Text', text: '▾ HIDE' }))?.props).toMatchObject({ color: 'inactive' })
  expect((await ui.find({ type: 'Text', text: /S3 Sharing/ }))?.props).toMatchObject({ color: 'inactive' })

  // Every colour a Text carries is one of the host's theme keys, and dimColor only beside the label role's.
  const KEYS = ['text', 'inactive', 'subtle', 'suggestion', 'warning', 'error', 'success', 'promptBorder', 'merged']
  const coloured = (await ui.findAll({ type: 'Text' })).filter(one => one.props.color !== undefined)
  expect(coloured.length).toBeGreaterThan(20)
  for (const one of coloured) {
    expect(KEYS, `${JSON.stringify(one.text)} ${String(one.props.color)}`).toContain(String(one.props.color))
    if (one.props.dimColor) expect(one.props.color).toBe('subtle')
  }
  for (const one of await ui.findAll({ type: 'Box' })) expect(one.props.backgroundColor).toBeUndefined()
  await ui.unmount()
})

test('the terminal keeps its Buttons: the words inside, painted with theme keys', async ($, on) => {
  mock.clock(on, { now: 1_000 })
  mock.store(on)
  engine(on, GOALS)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const row = await ui.find({ type: 'Button', key: 's2' })
  expect(row?.text).toMatch(/S2 Timeline/)
  expect((row?.children?.[0] as { props: { color: string } }).props.color).toBe('text')
  await ui.unmount()
})

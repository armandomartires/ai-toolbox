import { expect, test } from 'claude-code/testing'
import type { On } from 'claude-code'

import * as design from './design'
import { BAR_PX, barSvg } from './handle'
import { CONTROL, HANDLE_KEYS, IDENTITY, PEAK, ROLE, STATUS, SVG_OPACITY, TOGGLE_PX, agentState, elapsed, hms, keyOf, kit, paint, recall, remember, segments, toggleSvg } from './design'

test('every role resolves to a host theme key, never hex, and never claude or autoAccept', () => {
  expect(ROLE).toEqual({
    primary: { key: 'text' },
    body: { key: 'inactive' },
    label: { key: 'subtle', isDim: true },
    accent: { key: 'suggestion' },
    caution: { key: 'warning' },
    critical: { key: 'error' },
    positive: { key: 'success' },
    line: { key: 'promptBorder' },
    series: { key: 'merged' },
  })
  for (const { key } of Object.values(ROLE)) expect([key, /^[a-zA-Z]+$/.test(key), (key as string) === 'claude' || (key as string) === 'autoAccept']).toEqual([key, true, false])
})

test('paint gives a Text its key, and dimColor only for the label role; keyOf is the bare key', () => {
  expect(paint('primary')).toEqual({ color: 'text' })
  expect(paint('body')).toEqual({ color: 'inactive' })
  expect(paint('label')).toEqual({ color: 'subtle', dimColor: true })
  expect(paint('accent')).toEqual({ color: 'suggestion' })
  expect(keyOf('line')).toBe('promptBorder')
  expect(keyOf('label')).toBe('subtle')
  // The peak is `text` with weight, a control is the body role, and no role is a fill.
  expect(PEAK).toEqual({ weight: 'bold' })
  expect(CONTROL).toBe('body')
  expect(SVG_OPACITY).toEqual({ primary: 1, body: 0.7, label: 0.5, faint: 0.3 })
})

test('the module exports no theme machinery and no hex tokens (ADR-0071)', () => {
  const gone = ['syncTheme', 'watchTheme', 'setTheme', 'themeArg', 'THEME_USAGE', 'themeOf', 'theme', 'controlToken', 'color', 'TOKENS', 'SIGMA']
  for (const name of gone) expect([name, name in design]).toEqual([name, false])
  expect(Object.keys(design).filter(name => /theme|sigma/i.test(name))).toEqual([])
})

test('identity glyphs are single, distinct, and never a status glyph', () => {
  const glyphs = IDENTITY.flat()
  expect(new Set(glyphs).size).toBe(glyphs.length)
  for (const g of glyphs) expect([g, g.length, '●○◌◐◑▲◆'.includes(g)]).toEqual([g, 1, false])
  expect(agentState('running')).toEqual({ role: 'accent', word: 'RUNNING' })
  expect(agentState('failed')).toEqual({ role: 'critical', word: 'FAILED' })
  expect(agentState('completed').role).toBe('primary')
  expect(STATUS.nominal.role).toBe('accent')
  expect(STATUS.offline.role).toBe('label')
  expect(agentState('killed').word).toBe('STOPPED')
  expect(STATUS.caution.glyph).toBe('▲')
})

test('times, durations and meters', () => {
  expect(hms(3_723_000)).toBe('01:02:03')
  expect(hms(0)).toBe('00:00:00')
  expect(elapsed(12_000)).toBe('12s')
  expect(elapsed(65_000)).toBe('1m05s')
  expect(elapsed(3_840_000)).toBe('1h04m')
  expect(segments(3, 5, 10)).toEqual({ on: '▰▰▰▰▰▰', off: '▱▱▱▱' })
  expect(segments(0, 0, 3)).toEqual({ on: '', off: '▱▱▱' })
})

test('a remembered result is found by its text, with or without the plugin prefix, and only the last 50', () => {
  remember('first answer', { n: 0 })
  expect(recall<{ n: number }>('first answer')).toEqual({ n: 0 })
  expect(recall<{ n: number }>('my-mod: first answer')).toEqual({ n: 0 })
  expect(recall('never said')).toBeUndefined()
  for (let i = 1; i <= 50; i++) remember(`answer ${i}`, { n: i })
  expect(recall('first answer')).toBeUndefined()
  expect(recall<{ n: number }>('answer 50')).toEqual({ n: 50 })
})

/** The engine beneath the template: commands and its own row drawing. */
const engine = (on: On) => {
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine</Text>
  })
}

const OUTPUT = (text: string) => ({
  plugin: 'my-mod',
  component: 'CommandOutput',
  props: { command: 'hello', args: 'Ada', text, isErrored: false },
}) as const

const PANE = (requestId: string, bodyColumns = 30) =>
  ({ plugin: 'my-mod', component: 'Pane', requestId, props: { title: 'x', isFocused: false, bodyColumns, placement: 'dock', scroll: { offset: 0, bodyRows: 10 }, view: {} } }) as const

test('/hello draws as a panel in theme keys, with no theme to read', async ($, on) => {
  engine(on)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const { text } = (await $.command.run({ command: 'hello', args: 'Ada' } as never)) as { text: string }

  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...OUTPUT(text), surface })
    expect((await ui.find({ type: 'Text', text: /^GREETING$/ }))?.props.color).toBe('text')
    expect((await ui.find({ type: 'Text', text: /^MY-MOD$/ }))?.props).toMatchObject({ color: 'subtle', dimColor: true })
    expect((await ui.find({ type: 'Text', text: /^Ada$/ }))?.props).toMatchObject({ color: 'text', tabular: true })
    expect((await ui.find({ type: 'Text', text: /SO FAR/ }))?.props).toMatchObject({ color: 'subtle', dimColor: true })
    await ui.unmount()
  }

  const term = await $.ui.mount({ ...OUTPUT(text), surface: 'terminal' })
  expect((await term.find({ type: 'Text', text: /^─+$/ }))?.props.color).toBe('promptBorder')
  await term.unmount()

  // A row this session never answered stays the engine's text.
  const old = await $.ui.mount({ ...OUTPUT('Hello from my-mod (9 so far).'), surface: 'terminal' })
  expect((await old.find({ type: 'Text' }))?.text).toBe('engine')
  await old.unmount()
})

test('/hello takes no theme argument: its hint is the name alone, and a theme word is a name', async ($, on) => {
  let hint: unknown
  on('command.register', (_, e) => {
    hint = (e as { argumentHint?: unknown }).argumentHint
    return { value: { command: e.name } }
  })
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  expect(hint).toBe('[name]')
  const { text } = (await $.command.run({ command: 'hello', args: 'theme dark' } as never)) as { text: string }
  expect(text).toBe('Hello from my-mod, theme dark (1 so far).')
})

test('a card panel is framed square on a desktop and bordered on the terminal, with no fill', async ($, on) => {
  // Drawn by the engine stub itself, so the kit is tested apart from any mod.
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { panel } = kit(ui, e.surface)
    return panel({ title: 'Card', width: 20, card: { height: 5 } }, <ui.Text>body</ui.Text>)
  })

  const term = await $.ui.mount({ ...PANE('card'), surface: 'terminal' })
  const outer = (await term.findAll({ type: 'Box' }))[0]
  expect([outer?.props.borderStyle, outer?.props.borderColor, outer?.props.backgroundColor]).toEqual(['single', 'promptBorder', undefined])
  await term.unmount()

  const desk = await $.ui.mount({ ...PANE('card'), surface: 'desktop' })
  const boxes = await desk.findAll({ type: 'Box' })
  expect(boxes[0]?.props.borderStyle).toBeUndefined()
  expect(boxes[0]?.props.backgroundColor).toBeUndefined()
  // Four clipped strips, each one cell thick, around the 20 × 5 card.
  const strips = boxes.filter(box => box.props.overflow === 'hidden').map(box => [box.props.width, box.props.height])
  expect(strips).toEqual([[20, 1], [20, 1], [1, 5], [1, 5]])
  await desk.unmount()
})

test('a bracketed panel has a square line border and primary brackets, with no fill and no height', async ($, on) => {
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { panel, innerWidth } = kit(ui, e.surface)
    expect(innerWidth(20)).toBe(16)
    return panel({ title: 'Frame', code: 'a-1', width: 20, bracketed: true }, <ui.Text>body</ui.Text>)
  })

  const desk = await $.ui.mount({ ...PANE('bracketed'), surface: 'desktop' })
  const boxes = await desk.findAll({ type: 'Box' })
  expect(boxes[0]?.props.backgroundColor).toBeUndefined()
  expect(boxes[0]?.props.height).toBeUndefined()
  expect(boxes[0]?.props.borderStyle).toBeUndefined()
  // Every clip is absolute and sized by its anchors, never by the panel's height.
  const clips = boxes.filter(box => box.props.overflow === 'hidden' && box.props.position === 'absolute')
  const inks = boxes.filter(box => box.props.borderStyle === 'single').map(box => box.props.borderColor)
  // Four border edges, and the header's rule (also a clipped border).
  expect(inks.filter(ink => ink === 'promptBorder').length).toBe(5)
  expect(inks.filter(ink => ink === 'text').length).toBe(8)
  const spans = clips.filter(clip => clip.props.top === 0 && clip.props.bottom === 0).length
  expect(spans).toBe(2)
  for (const clip of clips) expect(clip.props.height === 1 || clip.props.top === 0 && clip.props.bottom === 0).toBe(true)
  // Each bracket arm is cut from the very geometry of the border edge on its side, so they meet at the corner.
  const inner = (ink: string) =>
    boxes.filter(box => box.props.borderStyle === 'single' && box.props.borderColor === ink).map(box => box.props)
  const pick = (props: Record<string, unknown>) => ({ top: props.top, bottom: props.bottom, width: props.width, height: props.height, left: props.left, right: props.right })
  const lines = inner('promptBorder').map(pick)
  const arms = inner('text').map(pick)
  // Vertical arms: the left/right edge's inner Box, exactly.
  const vertical = arms.filter(arm => arm.width === 3)
  expect(vertical.length).toBe(4)
  for (const arm of vertical) expect(lines).toContainEqual(arm)
  // Horizontal arms: the top/bottom edge's inner Box, anchored on their own side.
  const horizontal = arms.filter(arm => arm.height === 3)
  expect(horizontal.length).toBe(4)
  for (const arm of horizontal) {
    const { left, right, ...rest } = arm
    expect(lines.some(line => line.top === rest.top && line.bottom === rest.bottom && line.width === rest.width && line.height === rest.height && (left ?? right) === -1)).toBe(true)
  }
  // The arms sit in the corner's own row: the vertical ones are clipped to one row at the top or bottom, never offset from it.
  const oneRow = clips.filter(clip => clip.props.height === 1 && clip.props.width === 1)
  expect(oneRow.map(clip => [clip.props.top, clip.props.bottom].filter(x => x !== undefined)).every(a => a.length === 1 && a[0] === 0)).toBe(true)
  // The header's rule is the inner width.
  expect((await desk.findAll({ type: 'Box' })).some(box => box.props.width === 16 && box.props.height === 1)).toBe(true)
  await desk.unmount()

  const term = await $.ui.mount({ ...PANE('bracketed'), surface: 'terminal' })
  const outer = (await term.findAll({ type: 'Box' }))[0]
  expect([outer?.props.borderStyle, outer?.props.borderColor, outer?.props.backgroundColor]).toEqual(['single', 'promptBorder', undefined])
  for (const glyph of ['┌', '┐', '└', '┘']) expect((await term.find({ type: 'Text', text: glyph }))?.props.color).toBe('text')
  await term.unmount()
})

test('a stat block: a label over a tabular primary value, the unit and caption in label caption, the delta positive or caution', async ($, on) => {
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { stat } = kit(ui, e.surface)
    return (
      <ui.Box flexDirection="column">
        {stat({ label: 'distance', value: '863', unit: 'ly', delta: '+2.1%', caption: 'to port' })}
        {stat({ label: 'loss', value: '4.0', delta: '-4.0 dB', size: 'md', status: 'critical' })}
        {stat({ label: 'x', value: '9', size: 'xl' })}
      </ui.Box>
    )
  })
  const ui = await $.ui.mount({ ...PANE('stat'), surface: 'desktop' })
  const text = async (t: RegExp) => (await ui.find({ type: 'Text', text: t }))?.props
  expect(await text(/^DISTANCE$/)).toMatchObject({ color: 'subtle', dimColor: true, size: 'caption' })
  expect(await text(/^863$/)).toMatchObject({ color: 'text', size: 'title', tabular: true })
  expect(await text(/^ LY$/)).toMatchObject({ color: 'subtle', dimColor: true, size: 'caption' })
  expect(await text(/^\+2\.1%$/)).toMatchObject({ color: 'success', size: 'caption' })
  expect(await text(/^-4\.0 dB$/)).toMatchObject({ color: 'warning' })
  expect(await text(/^TO PORT$/)).toMatchObject({ color: 'subtle', dimColor: true, size: 'caption' })
  // A value is coloured only when out of limits; md is a heading.
  expect(await text(/^4\.0$/)).toMatchObject({ color: 'error', size: 'heading', tabular: true })
  expect((await text(/^9$/))?.size).toBe('title')
  await ui.unmount()
})

test('stats: a straight divider in line between the blocks, none after the last', async ($, on) => {
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { stats } = kit(ui, e.surface)
    return stats(40, [
      { label: 'a', value: '1' },
      { label: 'b', value: '2' },
      { label: 'c', value: '3', caption: 'three' },
    ])
  })

  const desk = await $.ui.mount({ ...PANE('stats', 40), surface: 'desktop' })
  const lines = (await desk.findAll({ type: 'Box' })).filter(box => box.props.borderStyle === 'single' && box.props.borderColor === 'promptBorder')
  expect(lines.length).toBe(2)
  for (const line of lines) expect(line.props).toMatchObject({ top: -1, bottom: -1, left: 0, width: 3 })
  await desk.unmount()

  const term = await $.ui.mount({ ...PANE('stats', 40), surface: 'terminal' })
  const bars = (await term.findAll({ type: 'Text', text: '│' })).filter(one => one.props.color === 'promptBorder')
  // Two dividers, each as tall as the tallest block (label, value and a caption: three rows); no divider after the last block.
  expect(bars.length).toBe(2 * 3)
  const all = await term.findAll({ type: 'Text' })
  expect(all[all.length - 1]?.text).toBe('THREE')
  await term.unmount()
})

test('a pressable on a desktop: its words a Text, a blank Button over them no longer than its label, held in a Box that does not shrink; the terminal keeps its Button', async ($, on) => {
  // A desktop cuts a native Button's label wider than the Button and paints `…` over the words (TASK-0252).
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { pressable } = kit(ui, e.surface)
    return pressable({ key: 'fold', label: '▾ HIDE', role: CONTROL, onPress: () => {} }, <ui.Text {...paint(CONTROL)}>▾ HIDE</ui.Text>)
  })

  const desk = await $.ui.mount({ ...PANE('press'), surface: 'desktop' })
  const all = await desk.findAll({})
  const at = all.findIndex(one => one.type === 'Button')
  const button = all[at]
  expect(button?.key).toBe('fold')
  expect(button?.text).toBe('\u2007'.repeat(Array.from('▾ HIDE').length))
  expect(all[at - 1]?.type).toBe('Box')
  expect(all[at - 1]?.props.flexShrink).toBe(0)
  expect(all[at - 2]?.props).toMatchObject({ position: 'absolute', overflow: 'hidden', height: 1 })
  expect((await desk.find({ type: 'Text', text: '▾ HIDE' }))?.props.color).toBe('inactive')
  await desk.unmount()

  const term = await $.ui.mount({ ...PANE('press'), surface: 'terminal' })
  expect((await term.find({ type: 'Button' }))?.text).toBe('▾ HIDE')
  expect(await term.find({ type: 'Box', text: /\u2007/ })).toBeUndefined()
  await term.unmount()
})

test('the toggle track is a square 28x14 frame in currentColor with an 8px knob 2px in: filled at 17px when on, hollow at 3px when off, stepped by opacity', () => {
  expect(TOGGLE_PX).toEqual({ width: 28, height: 14 })
  const on = toggleSvg(true)
  expect(on).toContain('width="28" height="14"')
  expect(on).toContain('<rect x="0.5" y="0.5" width="27" height="13" fill="none" stroke="currentColor" stroke-opacity="1" stroke-width="1"/>')
  expect(on).toContain('<rect x="17" y="3" width="8" height="8" fill="currentColor" fill-opacity="1"/>')
  const off = toggleSvg(false)
  expect(off).toContain('<rect x="3.5" y="3.5" width="7" height="7" fill="none" stroke="currentColor" stroke-opacity="0.7" stroke-width="1"/>')
  expect(off).not.toContain('fill="currentColor"')
  expect(toggleSvg(true, true)).toContain('fill-opacity="0.5"')
  expect(on).not.toContain(' rx=')
  for (const source of [on, off, toggleSvg(true, true), barSvg()]) expect(source).not.toMatch(/#[0-9a-fA-F]{3,8}\b/)
  expect(BAR_PX).toEqual({ width: 64, height: 3 })
  expect(barSvg()).toContain('fill="currentColor" fill-opacity="0.7"')
})

test('a toggle on a desktop: the track an Svg, the name and state Texts, a blank Button laid over them with no label; the terminal keeps its glyphs', async ($, on) => {
  // A desktop draws a Button's label as its own text over the Texts in it, so the switch never showed (seen live 2026-11-08).
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { toggle } = kit(ui, e.surface)
    return (
      <ui.Box flexDirection="column">
        {toggle({ key: 't-on', label: 'agent-watch', isOn: true, onPress: () => {} })}
        {toggle({ key: 't-off', label: 'compass', isOn: false, onPress: () => {} })}
        {toggle({ key: 't-self', label: 'switchboard', isOn: true, onText: 'always on' })}
      </ui.Box>
    )
  })

  const desk = await $.ui.mount({ ...PANE('tg', 40), surface: 'desktop' })
  const svgs = await desk.findAll({ type: 'Svg' })
  expect(svgs.map(one => one.props.alt)).toEqual(['AGENT-WATCH ON', 'COMPASS OFF', 'SWITCHBOARD ALWAYS ON'])
  expect(svgs.map(one => [one.props.width, one.props.height])).toEqual([[28, 14], [28, 14], [28, 14]])
  expect(String(svgs[0]?.props.source)).toBe(toggleSvg(true))
  expect(String(svgs[1]?.props.source)).toBe(toggleSvg(false))
  expect(String(svgs[2]?.props.source)).toBe(toggleSvg(true, true))
  const buttons = await desk.findAll({ type: 'Button' })
  expect(buttons.map(one => one.key)).toEqual(['t-on', 't-off'])
  for (const one of buttons) {
    // No words a desktop could draw over the switch: the kit reports the blank as its label, and nothing else.
    expect(String(one.props.label ?? '').trim()).toBe('')
    expect(String(one.text).trim()).toBe('')
  }
  // A toggle's name is a row, not a title: the body role while on, the label role while off or disabled.
  for (const [name, color, isDim] of [[' AGENT-WATCH', 'inactive', undefined], [' COMPASS', 'subtle', true], [' SWITCHBOARD', 'subtle', true]] as const) {
    const drawn = await desk.find({ type: 'Text', text: name })
    expect([drawn?.props.color, drawn?.props.dimColor]).toEqual([color, isDim])
    expect(drawn?.props.weight).toBeUndefined()
  }
  expect(await desk.find({ type: 'Text', text: /^\[ ■\]$/ })).toBeUndefined()
  await desk.unmount()

  const term = await $.ui.mount({ ...PANE('tg', 40), surface: 'terminal' })
  expect(await term.find({ type: 'Svg' })).toBeUndefined()
  expect((await term.find({ type: 'Button', key: 't-on' }))?.props.label).toBe('AGENT-WATCH ON')
  expect((await term.findAll({ type: 'Text', text: /^\[ ■\]$/ })).map(one => one.props.color)).toEqual(['text', 'subtle'])
  expect((await term.find({ type: 'Text', text: /^\[■ \]$/ }))?.props.color).toBe('inactive')
  const termName = await term.find({ type: 'Text', text: ' AGENT-WATCH' })
  expect(termName?.props.color).toBe('inactive')
  expect(termName?.props.weight).toBeUndefined()
  expect((await term.find({ type: 'Text', text: ' COMPASS' }))?.props.color).toBe('subtle')
  await term.unmount()
})

test('outline is four straight edges anchored to its box on every side, so it follows the box a desktop lays out', async ($, on) => {
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const { outline } = kit(ui, e.surface)
    return <ui.Box width={20} height={6}>{outline()}</ui.Box>
  })
  const ui = await $.ui.mount({ ...PANE('outline'), surface: 'desktop' })
  const strips = (await ui.findAll({ type: 'Box' })).filter(box => box.props.overflow === 'hidden')
  expect(strips.length).toBe(4)
  const sides = strips.map(box => ['top', 'bottom', 'left', 'right'].filter(side => box.props[side] === 0))
  expect(sides).toEqual([['top', 'left', 'right'], ['bottom', 'left', 'right'], ['top', 'bottom', 'left'], ['top', 'bottom', 'right']])
  expect(strips.map(box => [box.props.width, box.props.height])).toEqual([[undefined, 1], [undefined, 1], [1, undefined], [1, undefined]])
  await ui.unmount()
})

test('no drawn tree from any primitive carries a six-digit hex colour, on either surface', async ($, on) => {
  on('ui.render', ($, e) => {
    const ui = $.ui.resolve(e)
    const k = kit(ui, e.surface)
    return (
      <ui.Box flexDirection="column">
        {k.rule(10)}
        {k.frame(10, 4)}
        {k.label('label')}
        {k.value('1', 'ly')}
        {k.stat({ label: 'a', value: '1', unit: 'x', delta: '+1', caption: 'c', status: 'critical' })}
        {k.stats(30, [{ label: 'a', value: '1' }, { label: 'b', value: '2', delta: '-1' }])}
        {(['nominal', 'info', 'caution', 'critical', 'offline'] as const).map(status => k.badge(status))}
        {k.meter(2, 5, 10)}
        {k.panel({ title: 'plain', code: 'p', width: 24 }, <ui.Text>body</ui.Text>)}
        {k.panel({ title: 'card', width: 24, card: { height: 5 } }, <ui.Text>body</ui.Text>)}
        {k.panel({ title: 'bracketed', width: 24, bracketed: true }, <ui.Text>body</ui.Text>)}
        {k.toggle({ key: 'a', label: 'on', isOn: true, onPress: () => {} })}
        {k.toggle({ key: 'b', label: 'off', isOn: false, onPress: () => {} })}
        {k.toggle({ key: 'c', label: 'fixed', isOn: true })}
        {k.pressable({ key: 'p', label: 'HIDE', role: CONTROL, onPress: () => {} }, <ui.Text {...paint(CONTROL)}>HIDE</ui.Text>)}
      </ui.Box>
    )
  })
  const HEX = /#[0-9a-fA-F]{6}/
  for (const surface of ['terminal', 'desktop', 'mobile'] as const) {
    const ui = await $.ui.mount({ ...PANE(`hex-${surface}`, 40), surface })
    const all = await ui.findAll({})
    // The scan must reach the colours it checks: keys on every surface, the Svg and the handle on the desktop.
    const drawn = JSON.stringify(all.map(one => ({ type: one.type, key: one.key, text: one.text, props: one.props })))
    expect([surface, all.length > 30]).toEqual([surface, true])
    expect(drawn).toContain('promptBorder')
    expect(drawn).toContain('suggestion')
    if (surface === 'desktop') expect(drawn).toContain('currentColor')
    expect([surface, HEX.exec(drawn)?.[0]]).toEqual([surface, undefined])
    await ui.unmount()
  }
})

test('a panel handle is painted with theme keys, one per role of the design, and its bar in currentColor', () => {
  // A `Client` can only be mounted from a module the plugin loads, and the template's /hello sizes no panel; the colours it is handed are data.
  expect(HANDLE_KEYS).toEqual({ line: keyOf('body'), hot: keyOf('accent'), text: keyOf('label'), edge: keyOf('line'), bracket: keyOf('primary') })
  expect(JSON.stringify(HANDLE_KEYS)).not.toMatch(/#[0-9a-fA-F]{6}/)
  expect(barSvg()).toContain('currentColor')
})

// The design module for mods: roles, status vocabulary and drawing primitives,
// as the engine's Box/Text trees can carry them (ADR-0043, ADR-0071).
//
// ONE OWNER: mods/_template/claude/hooks/design.tsx. Every other mods/*/claude/hooks/design.tsx
// is a byte-identical copy, because the sandbox cannot share a module between
// mods; tests/validate.sh (scripts/check-mods.py, rule 7) fails on a copy that
// differs. Change it here, then copy it to every mod.
//
// The rules every mod's surfaces follow:
// - Theme keys only, never hex. A mod names a role (`ROLE`), which resolves to
//   one of the host's theme keys; the surface resolves the key itself, so a mod
//   follows the person's theme, its light/dark switch and a custom theme, and
//   reads nothing (ADR-0071). Not `claude` or `autoAccept`: they keep the
//   host's own colour whatever the theme. `merged` is a data series, never a state.
// - Colour is state. Monochrome by default; accent (running, nominal), caution
//   and critical mark a state, always beside its glyph or word; `positive` only
//   a signed positive delta or a finished thing. The glyph is identity.
// - Hierarchy by role: label (`subtle`, dimmed: labels, units, times) → body
//   (`inactive`) → primary (`text`: titles, values). The one peak on a screen,
//   a selected or active element, is `text` with weight, never a fill.
// - Line, not fill: rules and frames in `line`. A mod paints no background,
//   because the host has no theme key for a surface.
// - Square: a desktop rounds every Box border, so frames and rules are drawn
//   as edges clipped from a bordered Box (`rule`, `frame`, a bracketed panel).
// - Titles, labels, buttons and tags uppercase; body text sentence case.
//   Numbers `tabular`, with a unit in the label role. Identifiers uppercase
//   with hyphens. `weight`, never the deprecated `bold`.
// - Inside an `Svg` a key cannot reach: its `currentColor` is the surface's text
//   colour, so an Svg draws in `currentColor` and steps its hierarchy with
//   `opacity` (`SVG_OPACITY`), and shows on/off by a filled or a hollow shape.
//
// Layout the host cannot carry, so this file does not try: typefaces, radius,
// shadows and a background grid. A bracketed panel draws its corner brackets
// as the border's own edges clipped to a 2-cell and a 1-row arm (`┌ ┐ └ ┘` on a
// terminal), so each arm lies on the line it sits on. Motion is a glyph pulse
// only, and only while something runs.
//
// Every panel in a pane is resizable (ADR-0053): `panel({ ..., resize })` draws
// the handle on its bottom edge (`handle.tsx`, a surface module every mod
// carries) and holds its body at the rows dragged to; the mod's `ui.message`
// hook answers with `resizeAnswer` into one `panelRows` value, read back with
// `heldOf`. A part more than one mod can use is built here, or beside this file
// in the template, never inside one mod.
import type { ElementTable, RenderChildren, RenderSurface } from 'claude-code'

import { BAR_PX, barSvg, heldRows, hintText } from './handle'

/** The host's theme keys a mod may paint with. */
export type ThemeKey = 'text' | 'inactive' | 'subtle' | 'suggestion' | 'warning' | 'error' | 'success' | 'promptBorder' | 'merged'

/** What a mod says it is drawing; `ROLE` says which key paints it. */
export type Role = 'primary' | 'body' | 'label' | 'accent' | 'caution' | 'critical' | 'positive' | 'line' | 'series'

/** Role to theme key (ADR-0071 clause 1); `isDim` steps the key one grey lower, where `subtle` and `inactive` draw alike. */
export const ROLE: Record<Role, { key: ThemeKey; isDim?: true }> = {
  primary: { key: 'text' },
  body: { key: 'inactive' },
  label: { key: 'subtle', isDim: true },
  accent: { key: 'suggestion' },
  caution: { key: 'warning' },
  critical: { key: 'error' },
  positive: { key: 'success' },
  line: { key: 'promptBorder' },
  series: { key: 'merged' },
}

/** A Text's colour props for a role: `<Text {...paint('label')}>`. */
export const paint = (role: Role): { color: ThemeKey; dimColor?: true } =>
  ROLE[role].isDim === true ? { color: ROLE[role].key, dimColor: true } : { color: ROLE[role].key }

/** A role's theme key, for what takes a colour and no `dimColor`: a Box's `borderColor`, a Client's props. */
export const keyOf = (role: Role): ThemeKey => ROLE[role].key

/** A panel's resize handle colours (`HandleProps`) as theme keys, since a `Client` has no module to resolve a role. */
export const HANDLE_KEYS = { line: 'inactive', hot: 'suggestion', text: 'subtle', edge: 'promptBorder', bracket: 'text' } as const satisfies Record<string, ThemeKey>

/** The weight of the one peak on a screen, or a selected or active element: with `paint('primary')`, in place of a fill. */
export const PEAK = { weight: 'bold' } as const

/** The role of a control's words (a fold toggle's `▾ HIDE`): the host keeps `inactive` readable in both modes. */
export const CONTROL: Role = 'body'

/** The opacity steps of an `Svg` drawn in `currentColor`: the roles' hierarchy, since a key cannot reach inside one. */
export const SVG_OPACITY = { primary: 1, body: 0.7, label: 0.5, faint: 0.3 } as const

/** A blank the width of a digit (U+2007): a desktop's pressable lays these over the words it presses (`kit().pressable`). */
const FIGURE_SPACE = ' '

/** The four states of the design, and offline: a glyph, a role, a default word. */
export type Status = 'nominal' | 'info' | 'caution' | 'critical' | 'offline'

export const STATUS: Record<Status, { glyph: string; role: Role; word: string }> = {
  nominal: { glyph: '●', role: 'accent', word: 'NOMINAL' },
  info: { glyph: '○', role: 'body', word: 'INFO' },
  caution: { glyph: '▲', role: 'caution', word: 'CAUTION' },
  critical: { glyph: '◆', role: 'critical', word: 'CRITICAL' },
  offline: { glyph: '○', role: 'label', word: 'OFFLINE' },
}

/**
 * A subagent's identity: one glyph pair per agent, solid and hollow, fixed
 * when it is first seen. Monochrome, one cell wide, and none of the status
 * glyphs (● ○ ◌ ◐ ◑ ▲ ◆), so its colour is free to say its state.
 */
export const IDENTITY: readonly (readonly [string, string])[] = [
  ['■', '□'],
  ['⬢', '⬡'],
  ['✦', '✧'],
  ['★', '☆'],
  ['⬟', '⬠'],
  ['▮', '▯'],
  ['✚', '✛'],
]

/** A subagent's state: the role of its glyph, and the word for it. */
export const agentState = (status: string): { role: Role; word: string } => {
  switch (status) {
    case 'running':
      return { role: 'accent', word: 'RUNNING' }
    case 'pending':
    case 'waiting':
      return { role: 'body', word: 'WAITING' }
    case 'idle':
      return { role: 'body', word: 'IDLE' }
    case 'completed':
      return { role: 'primary', word: 'DONE' }
    case 'failed':
      return { role: 'critical', word: 'FAILED' }
    case 'killed':
      return { role: 'label', word: 'STOPPED' }
    default:
      return { role: 'label', word: status.toUpperCase() }
  }
}

export const fit = (text: string, columns: number) =>
  text.length <= columns ? text : `${text.slice(0, Math.max(1, columns - 1))}…`

/** A compact duration: `12s`, `3m05s`, `1h04m`. */
export const elapsed = (ms: number) => {
  const s = Math.max(0, Math.round(ms / 1000))
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  return m < 60 ? `${m}m${String(s % 60).padStart(2, '0')}s` : `${Math.floor(m / 60)}h${String(m % 60).padStart(2, '0')}m`
}

/** A duration as the design prints a time: `HH:MM:SS`. */
export const hms = (ms: number) => {
  const s = Math.max(0, Math.round(ms / 1000))
  const two = (n: number) => String(n).padStart(2, '0')
  return `${two(Math.floor(s / 3600))}:${two(Math.floor(s / 60) % 60)}:${two(s % 60)}`
}

/** A meter's segments: `▰` for each one on, `▱` for the rest. */
export const segments = (done: number, total: number, width: number) => {
  const cells = Math.max(1, width)
  const on = total > 0 ? Math.round((cells * Math.min(done, total)) / total) : 0
  return { on: '▰'.repeat(on), off: '▱'.repeat(cells - on) }
}

const OUTPUT_MAX = 50
const outputs = new Map<string, unknown>()

/**
 * Keeps a command's structured result under the exact text it answers, so
 * its `CommandOutput` hook can draw that text as a tree. The last 50 only.
 */
export const remember = <T,>(text: string, data: T) => {
  outputs.delete(text)
  outputs.set(text, data)
  while (outputs.size > OUTPUT_MAX) outputs.delete(outputs.keys().next().value as string)
  return text
}

/** The result kept for a row's text, with or without the `<plugin>: ` the row may lead with. */
export const recall = <T,>(text: string): T | undefined => {
  if (outputs.has(text)) return outputs.get(text) as T
  const cut = text.indexOf(': ')
  return cut === -1 ? undefined : (outputs.get(text.slice(cut + 2)) as T | undefined)
}

type Ui = ElementTable<RenderSurface>

/**
 * A panel the person sizes by dragging its bottom edge (ADR-0053). `key` is
 * the handle's `Client` key, unique in its pane; `rows` the rows the body
 * takes when it sizes itself, where a drag starts; `held` what `heldOf` read
 * (undefined: automatic); `min` the fewest rows a drag holds the body at.
 */
export type Resize = { key: string; rows: number; held?: number; min: number }

/** Every held body height of a mod, one `$.state` value, by pane, handle and surface (`heldKey`). */
export type PanelRows = Record<string, number>

/** The surfaces whose element table has `Client`: only there is a handle drawn and a height held. */
export const RESIZED = ['terminal', 'desktop'] as const

const heldKey = (requestId: string, key: string, surface: string) => `${requestId}/${key}@${surface}`

/** The rows the person held a panel's body at on this pane and surface; undefined while it sizes itself. */
export const heldOf = (rows: PanelRows, e: { requestId: string; surface: string }, key: string) =>
  (RESIZED as readonly string[]).includes(e.surface) ? rows[heldKey(e.requestId, key, e.surface)] : undefined

/**
 * A mod's `ui.message` hook for its panels' handles: `mins` names each handle
 * it draws in the pane with its floor; `write` is the mod's own update of its
 * `panelRows` atom (atoms are read off the file that declares them). Resolves
 * to the answer, or undefined for a post that is no handle's, to pass on:
 * `(await resizeAnswer(e, MINS, fn => update($, panelRows, fn))) ?? next(e)`.
 */
export const resizeAnswer = async (
  e: { requestId: string; element: string; surface: string; data: unknown },
  mins: Record<string, number>,
  write: (fn: (now: PanelRows) => PanelRows) => Promise<unknown>,
): Promise<{ props?: unknown } | undefined> => {
  const min = mins[e.element]
  if (min === undefined || !(RESIZED as readonly string[]).includes(e.surface)) return undefined
  const asked = heldRows(e.data, min)
  if (asked === undefined) return undefined
  const at = heldKey(e.requestId, e.element, e.surface)
  await write(now => {
    const { [at]: _, ...rest } = now
    return asked === null ? rest : { ...rest, [at]: asked }
  })
  // The instance's next rows at once, so a drag's next move does not wait on the redraw; automatic waits for it, which alone knows the rows drawn.
  return asked === null ? {} : { props: { rows: asked, isAuto: false } }
}

/** One stat block: `value` pre-formatted, `delta` with its sign, `status` the role of a value out of limits. */
export type StatBlock = { label: string; value: string; unit?: string; delta?: string; caption?: string; size?: 'md' | 'lg' | 'xl'; status?: Role }

/** The toggle's track in CSS pixels: 28 by 14, a 1px frame. */
export const TOGGLE_PX = { width: 28, height: 14 } as const

/**
 * The toggle's track as `Svg` markup, drawn in `currentColor` (the surface's text colour, the only one an Svg
 * reaches): a square 1px frame and an 8px knob, 2px inside the frame on each side. The knob is at the right and
 * filled when on, at the left and hollow when off, so the state does not rest on a colour; the whole track steps
 * with `opacity`: primary when on, body when off, label when `isDisabled`.
 */
export const toggleSvg = (isOn: boolean, isDisabled = false) => {
  const level = isDisabled ? SVG_OPACITY.label : isOn ? SVG_OPACITY.primary : SVG_OPACITY.body
  const knob = isOn
    ? `<rect x="17" y="3" width="8" height="8" fill="currentColor" fill-opacity="${level}"/>`
    : `<rect x="3.5" y="3.5" width="7" height="7" fill="none" stroke="currentColor" stroke-opacity="${level}" stroke-width="1"/>`
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" width="${TOGGLE_PX.width}" height="${TOGGLE_PX.height}" viewBox="0 0 ${TOGGLE_PX.width} ${TOGGLE_PX.height}">` +
    `<rect x="0.5" y="0.5" width="${TOGGLE_PX.width - 1}" height="${TOGGLE_PX.height - 1}" fill="none" stroke="currentColor" stroke-opacity="${level}" stroke-width="1"/>` +
    `${knob}</svg>`
  )
}

/**
 * The primitives for one drawing: `ui` is what `$.ui.resolve(e)` returned and
 * `surface` the input's, since a terminal and a desktop draw edges apart.
 */
export const kit = (ui: Ui, surface: RenderSurface) => {
  const { Box, Button, Text } = ui
  const isTerminal = surface === 'terminal'

  /** A straight horizontal line, `width` cells, in `line` unless told. */
  const rule = (width: number, role: Role = 'line') =>
    isTerminal ? (
      <Text {...paint(role)}>{'─'.repeat(Math.max(1, width))}</Text>
    ) : (
      <Box width={width} height={1} overflow="hidden">
        <Box position="absolute" top={0} left={-1} width={width + 2} height={3} borderStyle="single" borderColor={keyOf(role)} />
      </Box>
    )

  /** A square frame `width` × `height` cells, laid under what follows it (a desktop rounds a plain border). */
  const frame = (width: number, height: number, role: Role = 'line') => {
    const side = (clip: Record<'top' | 'left' | 'width' | 'height', number>, inner: Record<'top' | 'left' | 'width' | 'height', number>) => (
      <Box position="absolute" {...clip} overflow="hidden">
        <Box position="absolute" {...inner} borderStyle="single" borderColor={keyOf(role)} />
      </Box>
    )
    return [
      side({ top: 0, left: 0, width, height: 1 }, { top: 0, left: -1, width: width + 2, height: 3 }),
      side({ top: height - 1, left: 0, width, height: 1 }, { top: -2, left: -1, width: width + 2, height: 3 }),
      side({ top: 0, left: 0, width: 1, height }, { top: -1, left: 0, width: 3, height: height + 2 }),
      side({ top: 0, left: width - 1, width: 1, height }, { top: -1, left: -2, width: 3, height: height + 2 }),
    ]
  }

  /** An uppercase field label, column head or group name, in the label role. */
  const label = (text: string) => (
    <Text {...paint('label')} size="caption" wrap="truncate-end">
      {text.toUpperCase()}
    </Text>
  )

  /** A value in the primary role, tabular, with its unit in the label role. */
  const value = (text: string, unit?: string, role: Role = 'primary') => (
    <Box flexDirection="row" flexShrink={0}>
      <Text {...paint(role)} tabular>
        {text}
      </Text>
      {unit !== undefined && (
        <Text {...paint('label')} size="caption">
          {` ${unit.toUpperCase()}`}
        </Text>
      )}
    </Box>
  )

  /**
   * The design's stat block (Readout): a label over a large tabular value in
   * the primary role with its unit in the label role after it, an optional
   * delta under it (positive from a `+`, caution from a `-`) and a caption. A
   * value is coloured only when it is out of limits: pass its `status` role.
   */
  const stat = (opts: StatBlock) => (
    <Box flexDirection="column" flexShrink={1}>
      {label(opts.label)}
      <Box flexDirection="row" flexShrink={0}>
        <Text {...paint(opts.status ?? 'primary')} size={opts.size === 'md' ? 'heading' : 'title'} weight={opts.size === 'xl' ? 'bold' : undefined} tabular>
          {opts.value}
        </Text>
        {opts.unit !== undefined && (
          <Text {...paint('label')} size="caption">
            {` ${opts.unit.toUpperCase()}`}
          </Text>
        )}
      </Box>
      {opts.delta !== undefined && (
        <Text {...paint(opts.delta.startsWith('+') ? 'positive' : opts.delta.startsWith('-') ? 'caution' : 'label')} size="caption" tabular>
          {opts.delta}
        </Text>
      )}
      {opts.caption !== undefined && (
        <Text {...paint('label')} size="caption" wrap="truncate-end">
          {opts.caption.toUpperCase()}
        </Text>
      )}
    </Box>
  )

  /** A row of equal-width stat blocks, `width` cells in all, a 1-cell vertical divider in `line` between them and none after the last (a row stretches it to the blocks' height). */
  const stats = (width: number, blocks: StatBlock[]) => {
    const count = Math.max(1, blocks.length)
    const each = Math.max(4, Math.floor((width - (count - 1)) / count))
    // A block's rows: its label and value, and the delta and caption it has.
    const rows = Math.max(2, ...blocks.map(one => 2 + (one.delta !== undefined ? 1 : 0) + (one.caption !== undefined ? 1 : 0)))
    const divider = isTerminal ? (
      <Box flexDirection="column" width={1} flexShrink={0}>
        {Array.from({ length: rows }, () => (
          <Text {...paint('line')}>│</Text>
        ))}
      </Box>
    ) : (
      <Box width={1} flexShrink={0} overflow="hidden">
        <Box position="absolute" top={-1} bottom={-1} left={0} width={3} borderStyle="single" borderColor={keyOf('line')} />
      </Box>
    )
    return (
      <Box flexDirection="row" width={width}>
        {blocks.map((one, i) => [
          i > 0 && divider,
          <Box width={each} flexShrink={0} paddingLeft={i > 0 ? 1 : 0}>
            {stat(one)}
          </Box>,
        ])}
      </Box>
    )
  }

  /** A state: its glyph and word, in its role. */
  const badge = (status: Status, word = STATUS[status].word) => (
    <Box flexDirection="row" flexShrink={0}>
      <Text {...paint(STATUS[status].role)}>{STATUS[status].glyph}</Text>
      <Text {...paint(STATUS[status].role)} size="caption">
        {` ${word.toUpperCase()}`}
      </Text>
    </Box>
  )

  /** `done/total` as segments: on in the primary role (or the role given), off in `line`. */
  const meter = (done: number, total: number, width: number, role: Role = 'primary') => {
    const { on, off } = segments(done, total, width)
    return (
      <Box flexDirection="row" flexShrink={0}>
        {on !== '' && <Text {...paint(role)}>{on}</Text>}
        {off !== '' && <Text {...paint('line')}>{off}</Text>}
      </Box>
    )
  }

  /**
   * A straight edge `size` cells long, clipped from a bordered Box. It is
   * anchored to the panel's `top`/`bottom` and `left`/`right`, so it needs no
   * height: a Box with both `top` and `bottom` spans them.
   */
  const edge = (clip: Record<string, number>, inner: Record<string, number>, role: Role) => (
    <Box position="absolute" {...clip} overflow="hidden">
      <Box position="absolute" {...inner} borderStyle="single" borderColor={keyOf(role)} />
    </Box>
  )

  /**
   * The geometry of a panel's border, shared by its edges and its brackets so
   * an arm lies exactly on the line it sits on: a horizontal line at `v`
   * (top or bottom), `len` cells long from `side`, and a vertical line on
   * `side`, over `rows` (the whole height, or the corner's one row at `v`).
   */
  const hLine = (v: 'top' | 'bottom', side: 'left' | 'right', width: number, len: number, role: Role) =>
    edge({ [v]: 0, [side]: 0, width: len, height: 1 }, { [v]: 0, [side]: -1, width: width + 2, height: 3 }, role)
  const vLine = (side: 'left' | 'right', v: 'top' | 'bottom' | null, role: Role) =>
    edge(
      { ...(v === null ? { top: 0, bottom: 0 } : { [v]: 0, height: 1 }), [side]: 0, width: 1 },
      { top: -1, bottom: -1, [side]: 0, width: 3 },
      role,
    )

  /** The four straight edges of a bracketed panel `width` wide, in `line`, whatever its height. */
  const edges = (width: number) => [
    hLine('top', 'left', width, width, 'line'),
    hLine('bottom', 'left', width, width, 'line'),
    vLine('left', null, 'line'),
    vLine('right', null, 'line'),
  ]

  /**
   * A square outline that follows the box it is placed in: four straight edges anchored to its top/bottom and
   * left/right, so it needs neither width nor height (`frame` places edges at fixed offsets, which a desktop's own
   * layout can disagree with). Laid first in a relatively sized Box, it runs along that Box's border.
   */
  const outline = (role: Role = 'line') => [
    edge({ top: 0, left: 0, right: 0, height: 1 }, { top: 0, left: -1, right: -1, height: 3 }, role),
    edge({ bottom: 0, left: 0, right: 0, height: 1 }, { bottom: 0, left: -1, right: -1, height: 3 }, role),
    edge({ top: 0, bottom: 0, left: 0, width: 1 }, { top: -1, bottom: -1, left: 0, width: 3 }, role),
    edge({ top: 0, bottom: 0, right: 0, width: 1 }, { top: -1, bottom: -1, right: 0, width: 3 }, role),
  ]

  /** The four corner brackets in the primary role: the border's own edges clipped to a 2-cell horizontal and a 1-row vertical arm at each corner. */
  const brackets = (width: number) =>
    (['top', 'bottom'] as const).flatMap(v =>
      (['left', 'right'] as const).flatMap(side => [hLine(v, side, width, 2, 'primary'), vLine(side, v, 'primary')]),
    )

  /** A panel's inner width: its border and padding take two cells each side. */
  const innerWidth = (width: number) => Math.max(1, width - 4)

  /**
   * A panel: an uppercase title in the primary role with an optional code in
   * the label role at the right, a rule in `line` under it, then the body.
   * `bracketed` is the design's frame, one per region: a square 1px border in
   * `line` and primary-role corner brackets, drawn without the panel's height,
   * and no fill. Without it a panel draws no border; `card` frames it square,
   * which needs its height.
   */
  /**
   * A panel, sized by a drag on its bottom edge when `opts.resize` is given and
   * the surface draws a `Client` (ADR-0053): the body held at `resize.held`
   * rows, what does not fit cut; the handle laid over the frame's last row (a
   * bracketed panel) or drawn in the row under it (a plain one). On a desktop
   * the handle's region shows nothing: a 3px bar on the edge and, on hover, a
   * framed hint above it. Elsewhere, the panel alone.
   */
  const panel = (
    opts: { title: string; code?: string; width: number; bracketed?: boolean; card?: { height: number }; resize?: Resize },
    body: RenderChildren,
  ) => {
    const { Client, Svg } = ui as unknown as Record<'Client' | 'Svg', ((props: Record<string, unknown>) => never) | undefined>
    const r = opts.resize
    if (r === undefined || typeof Client !== 'function' || !(RESIZED as readonly string[]).includes(surface)) return drawPanel(opts, body)
    const held = r.held === undefined ? undefined : Math.max(r.min, r.held)
    const isFramed = opts.bracketed === true
    const sized = (
      <Box key={`${r.key}-body`} flexDirection="column" {...(held === undefined ? {} : { height: held, overflow: 'hidden' as const })}>
        {body}
      </Box>
    )
    // The handle's colours are theme keys, resolved by the surface like any Text's.
    const handle = (
      <Client
        key={r.key}
        module="./handle.tsx"
        width="100%"
        height={1}
        props={{
          rows: held ?? r.rows,
          min: r.min,
          isAuto: held === undefined,
          surface,
          isFramed,
          ...HANDLE_KEYS,
        }}
      />
    )
    // Absolute over a bracketed frame's last row (its border row on a terminal, the padding row whose foot is the edge on a desktop); a plain panel's in the row under it.
    const slot = (
      <Box key={`${r.key}-slot`} width={opts.width} height={1} {...(isFramed ? { position: 'absolute' as const, bottom: 0, left: 0 } : {})}>
        {!isTerminal && typeof Svg === 'function' && (
          <Box key={`${r.key}-bar`} position="absolute" bottom={0} left={0} width="100%" flexDirection="row" justifyContent="center">
            <Svg source={barSvg()} width={BAR_PX.width} height={BAR_PX.height} alt="Resize handle" />
          </Box>
        )}
        {/* No key: keyed, the reveal's hover would be its own, which the engine refuses; the keyed slot is what it answers to. */}
        {!isTerminal && (
          <Box position="absolute" bottom={1} left={0} width="100%" flexDirection="row" justifyContent="center" display="none" hover={{ display: 'flex' }}>
            <Box borderStyle="single" borderColor={keyOf('line')} paddingX={1}>
              <Text {...paint('primary')} size="caption">{hintText(held === undefined)}</Text>
            </Box>
          </Box>
        )}
        {handle}
      </Box>
    )
    return (
      <Box key={`${r.key}-frame`} flexDirection="column" width={opts.width}>
        {drawPanel(opts, sized)}
        {slot}
      </Box>
    )
  }

  const drawPanel = (
    opts: { title: string; code?: string; width: number; bracketed?: boolean; card?: { height: number } },
    body: RenderChildren,
  ) => {
    const head = (
      <Box flexDirection="row" justifyContent="space-between" width={opts.card || opts.bracketed ? innerWidth(opts.width) : opts.width}>
        <Text {...paint('primary')} weight="bold" wrap="truncate-end">
          {opts.title.toUpperCase()}
        </Text>
        {opts.code !== undefined && (
          <Box flexShrink={0} marginLeft={1}>
            <Text {...paint('label')} size="caption" tabular>
              {opts.code.toUpperCase()}
            </Text>
          </Box>
        )}
      </Box>
    )
    if (opts.bracketed) {
      // The terminal draws `single` with square corners and the glyphs sit on them (an absolute child is placed inside the border); a desktop rounds it, so there the edges are clipped.
      const corner = (glyph: string, pos: Record<string, number>) => (
        <Box position="absolute" {...pos}>
          <Text {...paint('primary')}>{glyph}</Text>
        </Box>
      )
      return (
        <Box
          width={opts.width}
          flexDirection="column"
          {...(isTerminal
            ? { borderStyle: 'single' as const, borderColor: keyOf('line'), paddingX: 1 }
            : { paddingX: 2, paddingY: 1 })}
        >
          {isTerminal
            ? [
                corner('┌', { top: -1, left: -1 }),
                corner('┐', { top: -1, right: -1 }),
                corner('└', { bottom: -1, left: -1 }),
                corner('┘', { bottom: -1, right: -1 }),
              ]
            : [...edges(opts.width), ...brackets(opts.width)]}
          {head}
          {rule(innerWidth(opts.width))}
          {body}
        </Box>
      )
    }
    if (!opts.card) {
      return (
        <Box flexDirection="column" width={opts.width}>
          {head}
          {rule(opts.width)}
          {body}
        </Box>
      )
    }
    // The terminal draws `single` with square corners; a desktop rounds it,
    // so there the card is padded and framed by four straight edges.
    return (
      <Box
        width={opts.width}
        flexDirection="column"
        {...(isTerminal ? { borderStyle: 'single' as const, borderColor: keyOf('line'), paddingX: 1 } : { paddingX: 2, paddingY: 1 })}
      >
        {!isTerminal && frame(opts.width, opts.card.height)}
        {head}
        {body}
      </Box>
    )
  }

  /**
   * The design's Toggle, a square on/off switch: its track with the knob at
   * the end it stands at, the label uppercase, then the state word (ON or
   * OFF) in the label role. On: the primary role, the knob filled. Off: the
   * body role, the knob hollow. With no `onPress` it is disabled: all of it in
   * the label role, and not pressable. The label is a row's name, not a title:
   * the body role while on, the label role while off.
   *
   * A `plain` Button holding Text, since only a Button takes a press and it
   * holds only strings and Text; the track is drawn in glyphs, so it stays
   * square on a desktop, which rounds a bordered Box. One press anywhere on
   * it flips it. Its `label` names the control and its state for a reader.
   */
  const toggle = (opts: { key: string; label: string; isOn: boolean; onPress?: () => void; onText?: string; offText?: string }) => {
    const isDisabled = opts.onPress === undefined
    const word = (opts.isOn ? (opts.onText ?? 'on') : (opts.offText ?? 'off')).toUpperCase()
    const trackRole: Role = isDisabled ? 'label' : opts.isOn ? 'primary' : 'body'
    const nameRole: Role = !isDisabled && opts.isOn ? 'body' : 'label'
    const { Svg } = ui as unknown as Record<'Svg', ((props: Record<string, unknown>) => never) | undefined>
    if (!isTerminal && typeof Svg === 'function') {
      // A desktop draws a Button's label as its own text, over whatever the Button holds, so the glyph track never
      // showed (seen live 2026-11-08). There the track is a square switch, an Svg in `currentColor`, the words are
      // Texts in their roles, and `pressable` lays a blank Button over the row.
      const said = `${opts.label.toUpperCase()} ${word}`
      const row = (
        <Box flexDirection="row" alignItems="center">
          <Svg source={toggleSvg(opts.isOn, isDisabled)} width={TOGGLE_PX.width} height={TOGGLE_PX.height} alt={said} />
          <Text {...paint(nameRole)} wrap="truncate-end">
            {` ${opts.label.toUpperCase()}`}
          </Text>
          <Text {...paint('label')} size="caption">
            {`  ${word}`}
          </Text>
        </Box>
      )
      // The blank covers the track (about three figure spaces wide) and the words, never more than is drawn.
      return isDisabled ? row : pressable({ key: opts.key, label: `   ${opts.label} ${word}`, role: trackRole, onPress: opts.onPress as () => void }, row)
    }
    const knob = (
      <Text {...paint(trackRole)} mono>
        {opts.isOn ? '[ ■]' : '[■ ]'}
      </Text>
    )
    const name = (
      <Text {...paint(nameRole)} wrap="truncate-end">
        {` ${opts.label.toUpperCase()}`}
      </Text>
    )
    const state = (
      <Text {...paint('label')} size="caption">
        {`  ${word}`}
      </Text>
    )
    if (isDisabled) {
      return (
        <Box flexDirection="row">
          {knob}
          {name}
          {state}
        </Box>
      )
    }
    return (
      <Button key={opts.key} label={`${opts.label.toUpperCase()} ${word}`} plain onPress={opts.onPress as () => void}>
        {knob}
        {name}
        {state}
      </Button>
    )
  }

  /**
   * Words the person presses, `shown` (Texts in their roles), with `label` the words exactly as `shown` draws them
   * (after any `fit`, never the uncut text) and `role` the first Text's role. The terminal draws a plain Button
   * holding them, in their colours, as before.
   *
   * A desktop draws a Button as its own native control and its label in the desktop's colour, whatever the Texts
   * in it say (authoring guide; the engine types: "a desktop a native button", no colour prop). There the words
   * are drawn outside any Button, in their roles, and the Button is laid over them, absolute and clipped to their
   * row: its label blank (figure spaces, one per character of `label`), and no `label` prop, which a desktop draws
   * as the button's own text over the words (a doubled, offset label, seen live 2026-11-07); `key` addresses it.
   * Unverified until seen live: that a press lands on the Button through the overlay (a `Client` in an absolute
   * Box takes the pointer, ADR-0053), and that a blank plain Button paints nothing over the words at rest.
   *
   * A desktop cuts a native Button's label that is wider than the Button and paints its own `…` at the cut, over
   * the words (seen live 2026-11-07): a blank longer than the words (`label` the uncut text), or one as
   * long whose figure spaces and the button's padding outrun the words' proportional glyphs (`HIDE`). So the blank
   * is never longer than `label`, and the Button sits in a Box that does not shrink (`flexShrink` 0): it keeps the
   * width of its blank, so there is nothing to cut, and the overlay's clip hides what passes the words.
   */
  const pressable = (opts: { key: string; label: string; role: Role; hotkey?: string; onPress: () => void }, shown: RenderChildren) =>
    isTerminal ? (
      <Button key={opts.key} plain hotkey={opts.hotkey} onPress={opts.onPress}>
        {shown}
      </Button>
    ) : (
      <Box flexDirection="row" flexShrink={1}>
        {shown}
        <Box position="absolute" top={0} left={0} width="100%" height={1} overflow="hidden">
          <Box flexShrink={0}>
            <Button key={opts.key} plain hotkey={opts.hotkey} onPress={opts.onPress}>
              <Text {...paint(opts.role)}>{FIGURE_SPACE.repeat(Math.max(1, Array.from(opts.label).length))}</Text>
            </Button>
          </Box>
        </Box>
      </Box>
    )

  return { rule, frame, outline, label, value, stat, stats, badge, meter, panel, toggle, pressable, innerWidth }
}

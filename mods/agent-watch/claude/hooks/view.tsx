import { atom, read, update } from 'claude-code'
import type { EngineInterface, RenderInput, UiMessageArgument, UiMessageResult } from 'claude-code'

import type { WatchOutput } from './model'
import { drawMeter } from './band'
import { renderSessions, SESSIONS_MIN } from './panel'
import { heldOf, kit, recall, resizeAnswer } from './design'

// The same $.state values register.tsx writes: the engine lists a module's
// reads and writes from atoms declared in that file.
const agents = atom({ plugin: 'agent-watch', key: 'agents' } as const, [])
const now = atom({ plugin: 'agent-watch', key: 'now' } as const, 0)
const tasks = atom({ plugin: 'agent-watch', key: 'tasks' } as const, [])
const runs = atom({ plugin: 'agent-watch', key: 'runs' } as const, [])
const tones = atom({ plugin: 'agent-watch', key: 'tones' } as const, {})
const background = atom({ plugin: 'agent-watch', key: 'background' } as const, [])
const main = atom({ plugin: 'agent-watch', key: 'main' } as const, {})
// The sessions this one started, written by follow.ts (ADR-0076).
const family = atom({ plugin: 'agent-watch', key: 'family' } as const, [])
// The rows the person dragged this mod's panels to (ADR-0053), read with `heldOf`, written by `resizeAnswer`.
const panelRows = atom({ plugin: 'agent-watch', key: 'panelRows' } as const, {})
// task-orchestrator's run, read and never written (types/index.d.ts, the mirror).
const ledger = atom({ plugin: 'task-orchestrator', key: 'ledger' } as const, [])
const policy = atom({ plugin: 'task-orchestrator', key: 'policy' } as const, 'balanced')
const enabled = atom({ plugin: 'task-orchestrator', key: 'enabled' } as const, false)

/**
 * The pane Compass owns (ADR-0048): the one place agent-watch names it.
 * Renaming Compass's pane breaks the slot silently, so a test pins it.
 */
export const COMPASS_PANE = 'task-compass'

/** The resize handle's `Client` key on the Sessions panel's bottom edge, in either pane: what `ui.message` names when it posts. */
export const SESSIONS_HANDLE = 'sessions-handle'
/** Each handle agent-watch draws with the fewest rows a drag holds its panel's body at. */
const MINS = { [SESSIONS_HANDLE]: SESSIONS_MIN }

// What the pane beneath the contribution last resolved to, so a live failure leaves one debug-log line (ADR-0048) and a redraw adds none.
let lastBelow = ''
const noteBelow = ($: EngineInterface, said: string) => {
  if (said === lastBelow) return
  lastBelow = said
  $.ui.log(`agent-watch: next(e) ${said}`, { to: 'debug' })
}

/** The state the Sessions panel is drawn from: the atoms this mod writes and the orchestrator's run it reads. */
const readState = async ($: EngineInterface) => {
  const [rows, at, list, all, held, orchTasks, orchPolicy, orchOn, bg, own, below] = await Promise.all([
    read($, agents),
    read($, now),
    read($, tasks),
    read($, runs),
    read($, tones),
    read($, ledger),
    read($, policy),
    read($, enabled),
    read($, background),
    read($, main),
    read($, family),
  ])

  return { agents: rows, now: at, tasks: list, runs: all, tones: held, ledger: orchTasks, policy: orchPolicy, isOrchOn: orchOn, background: bg, main: own, family: below }
}

/**
 * The Agents pane: the Sessions panel (`panel.tsx`, ADR-0047) and nothing
 * else, so no row of the pane is spent above it.
 */
export const renderPane = async ($: EngineInterface, e: RenderInput<'Pane'>) => {
  const state = await readState($)
  const { Box } = $.ui.resolve(e)
  const sessions = await renderSessions($, e, state, 0, { key: SESSIONS_HANDLE, held: heldOf(await read($, panelRows), e, SESSIONS_HANDLE) })

  return (
    <Box flexDirection="column" minHeight={e.props.scroll.bodyRows}>
      {sessions}
    </Box>
  )
}

/**
 * `/agent-watch`'s row as a panel of counts; none for a row this session
 * did not answer (a resume, a reload), which the engine draws as text. A
 * declaration: the engine follows `$` past an import only into one.
 */
export function renderOutput($: EngineInterface, e: RenderInput<'CommandOutput'>) {
  const out = recall<WatchOutput>(e.props.text)
  if (out === undefined || e.props.isErrored) return undefined
  const ui = $.ui.resolve(e)
  const { Box } = ui
  const { badge, label, panel, value } = kit(ui, e.surface)
  const width = Math.min(56, e.viewport?.columns ?? 56)

  return panel(
    { title: 'Agents', code: out.isPlaced ? 'pane open' : 'no pane here', width },
    <Box flexDirection="row" columnGap={2} flexWrap="wrap">
      {label('Running')}
      {value(String(out.running), undefined, out.running > 0 ? 'accent' : 'primary')}
      {label('Completed')}
      {value(String(out.completed))}
      {out.failed > 0 ? badge('critical', `${out.failed} failed or stopped`) : label('None failed')}
    </Box>,
  )
}

/**
 * Core's own drawing of a component, `{ type: 'engine', ref }`: what `next(e)` resolves to for the innermost hook when no plugin below drew the pane (the engine's types: core is the last hook). Embedded in a tree it nests the engine's frame in the pane's body or fails the tree whole, and the engine then draws its own pane over the board (ADR-0048, clause 3), so it is never embedded.
 */
const isEngineElement = (value: unknown) => typeof value === 'object' && value !== null && (value as { type?: unknown }).type === 'engine'

/**
 * agent-watch's part of Compass's pane (ADR-0048): what Compass draws, then
 * the progress meter, then the Sessions panel. The board's height is unknown
 * here, so no row is reserved and Compass's pane scrolls. An exported arrow,
 * passed by reference to `on(...)` in register.tsx as `renderPane` is: the
 * engine hands it `$` itself. The meter is `drawMeter`, the band's own.
 */
export const contributeSessions = async ($: EngineInterface, e: RenderInput<'Pane'>, next: (e: RenderInput<'Pane'>) => Promise<unknown>) => {
  const state = await readState($)
  // A rejected next(e) leaves the panel alone: the bottom of a pane's chain is unverified in the real engine, and a throw would cost Compass's board.
  // The same catch also hides an error thrown by Compass's own handler when
  // Compass is the hook beneath this one, so the panel draws without the
  // board; the debug log, not the screen, says so (`$.ui.log` to `debug`).
  let isRejected = false
  const resolved = await next(e).catch((error: unknown) => {
    isRejected = true
    noteBelow($, `rejected: ${error instanceof Error ? error.message : String(error)}`)
    return undefined
  })
  if (!isRejected) noteBelow($, resolved === undefined ? 'resolved nothing' : `resolved ${typeof resolved}${typeof resolved === 'object' && resolved !== null ? ` (type ${String((resolved as { type?: unknown }).type)})` : ''}`)
  // Core's own drawing is no part of the board (isEngineElement): it is left out, so the meter and the panel stand alone beneath a pane nobody else draws.
  const inner = isEngineElement(resolved) ? undefined : resolved
  const ui = $.ui.resolve(e)
  const { Box } = ui
  const meter = await drawMeter($, e)
  const sessions = await renderSessions($, e, state, 0, { key: SESSIONS_HANDLE, held: heldOf(await read($, panelRows), e, SESSIONS_HANDLE) })

  // One blank row above the meter and the panel, whichever mod drew first: without it the Sessions frame touches the Sprints frame whenever no meter stands between them.
  return (
    <Box flexDirection="column">
      {inner as never}
      <Box key="agent-watch-contribution" flexDirection="column" marginTop={1}>
        {meter}
        {sessions}
      </Box>
    </Box>
  )
}

/**
 * A drag on a handle in either pane: the rows it asks for are held for that
 * pane and surface, or let go back to automatic (ADR-0053). An exported
 * arrow, passed by reference to `on(...)` in register.tsx.
 */
export const sizeSessions = async ($: EngineInterface, e: UiMessageArgument, next: (e: UiMessageArgument) => Promise<UiMessageResult>) =>
  (await resizeAnswer(e, MINS, fn => update($, panelRows, fn))) ?? next(e)

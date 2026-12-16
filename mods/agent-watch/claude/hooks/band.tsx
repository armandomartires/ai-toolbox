import { atom, read } from 'claude-code'
import type { EngineInterface, On, RenderInput } from 'claude-code'

import { runningSubSessions } from './family'
import { fit, iconOf, isEnded, ledgerBadge, memberTone, progressOf } from './model'
import { drawnBackground, isOrchWorker, workersOf } from './sessions'
import { elapsed, kit, paint } from './design'
import { sessionSteps, stateGlyph, stateTone } from './sunburst'
import { PANE, TITLE } from './names'

// The same $.state values register.tsx writes: the engine lists a module's
// reads and writes from atoms declared in that file.
const agents = atom({ plugin: 'agent-watch', key: 'agents' } as const, [])
const frame = atom({ plugin: 'agent-watch', key: 'frame' } as const, 0)
const now = atom({ plugin: 'agent-watch', key: 'now' } as const, 0)
const tasks = atom({ plugin: 'agent-watch', key: 'tasks' } as const, [])
const runs = atom({ plugin: 'agent-watch', key: 'runs' } as const, [])
const tones = atom({ plugin: 'agent-watch', key: 'tones' } as const, {})
const background = atom({ plugin: 'agent-watch', key: 'background' } as const, [])
// The sessions this one started, written by follow.ts (ADR-0076).
const family = atom({ plugin: 'agent-watch', key: 'family' } as const, [])
// task-orchestrator's ledger, read and never written (types/index.d.ts, the mirror).
const ledger = atom({ plugin: 'task-orchestrator', key: 'ledger' } as const, [])
// Its switch and policy, read the same way (the `enabled` and `policy` of the mirror).
const enabled = atom({ plugin: 'task-orchestrator', key: 'enabled' } as const, false)
const policy = atom({ plugin: 'task-orchestrator', key: 'policy' } as const, 'balanced')

/** The widest the meter grows; it shrinks with the band. */
const BAR_MAX = 20

/**
 * A press's ask for the pane or a transcript, settled here: with no surface
 * attached the engine rejects it (`no-surface`), and the band then says
 * nothing rather than leave an error in the transcript (S019.T042).
 */
const quietly = (asked: Promise<unknown>) => void asked.catch(() => undefined)

/** The state a ledger task is drawn in: the Sessions panel's own words, so its glyph and colour are the panel's. */
const taskState = (status: string) => (status === 'queued' ? 'pending' : status)

/**
 * The one task every queued task waits on, when there is one: each queued
 * task's unfinished dependencies are that task alone.
 */
const waitOf = (all: readonly { id: string; status: string; deps: string[] }[], queued: readonly { deps: string[] }[]) => {
  const pending = queued.map(task => task.deps.filter(dep => all.find(other => other.id === dep)?.status !== 'completed'))
  const first = pending[0]?.[0]
  return first !== undefined && pending.every(deps => deps.length === 1 && deps[0] === first) ? first : undefined
}

/**
 * The meter and the running agents' glyphs: a meter of the task list's
 * progress, accent while it tracks and primary once done, the step in progress,
 * and the glyph of each running agent, pulsing, in the tone of the session
 * that owns it. The one drawing both the band above the prompt and the
 * contribution to Compass's pane call (ADR-0048); undefined while there is no
 * task list, no agent runs and orchestration is off (on, the idle line `ORCH <POLICY> · IDLE`). A declaration: the engine follows `$` past an
 * import only into one.
 */
export async function drawMeter($: EngineInterface, e: RenderInput<'AbovePrompt'> | RenderInput<'Pane'>) {
  const [list, rows, tick, at, all, held, orchTasks, isOn, mode, shells, below] = await Promise.all([
    read($, tasks),
    read($, agents),
    read($, frame),
    read($, now),
    read($, runs),
    read($, tones),
    read($, ledger),
    read($, enabled),
    read($, policy),
    read($, background),
    read($, family),
  ])
  const running = rows.filter(row => row.status === 'running')
  const own = progressOf(list)
  const { current } = own
  const isRun = orchTasks.some(task => !isEnded(task))
  // The pane centre's count: the list plus what sits below it, background commands included (S011.T029).
  // An open run draws the ledger instead, so it is not computed then; with no list the band draws no meter.
  // With sessions below it the centre counts theirs too, so the band does, even before this session keeps a list (ADR-0076).
  const { done, total } = (own.total === 0 && below.length === 0) || isRun ? own : sessionSteps({ rows, runs: all, tones: held, tasks: list, ledger: orchTasks, policy: mode, isOrchOn: isOn, background: shells }, at, below)
  const subs = runningSubSessions(below)
  if (total === 0 && running.length === 0 && !isRun && !isOn && subs === 0) return undefined
  // The orchestrator's switch and policy, shown while it is on.
  const orch = isOn ? `ORCH ${String(mode).toUpperCase()}` : ''

  const ui = $.ui.resolve(e as RenderInput<'AbovePrompt'>)
  const { Box, Button, Text } = ui
  const { label, meter, value } = kit(ui, e.surface)
  const cols = Math.max(20, e.props.bodyColumns)
  const width = Math.min(BAR_MAX, Math.max(5, Math.floor(cols / 4)))
  const count = `${done}/${total}`
  // Done only when nothing runs: a finished list with an agent or a background command still working is not done.
  const shellsRunning = drawnBackground(shells).filter(task => task.status === 'running').length
  const isDone = total > 0 && done === total && running.length === 0 && shellsRunning === 0 && subs === 0
  const sessions = { rows, runs: all, tones: held, tasks: list, ledger: orchTasks }
  // A glyph opens its agent's transcript in the main view; the step text
  // opens the Agents pane. No hotkeys: a bare digit in an empty composer
  // would press one.
  const icons = running.map(row => (
    <Button key={`band-agent-${row.id}`} plain onPress={() => quietly($.ui.view({ agentId: row.id }))}>
      <Text {...paint(memberTone(sessions, row.id))}>{`${iconOf('agent', row.status, tick)} `}</Text>
    </Button>
  ))
  const openPane = () => quietly($.ui.open({ id: PANE, title: TITLE }))

  // Orchestration on with nothing tracked: the band says it is on and idle.
  if (total === 0 && running.length === 0 && !isRun && subs === 0) {
    return (
      <Box flexDirection="row">
        <Button key="band-orch" plain onPress={openPane}>
          {label(`${orch} · IDLE`)}
        </Button>
      </Box>
    )
  }

  if (isRun) {
    // The orchestrator's run is what the band follows: a mark per ledger task in the Sessions panel's own glyphs and colours, done of all, the task running, and what waits.
    const cap = Math.max(5, Math.floor(cols / 3))
    const firstOpen = orchTasks.findIndex(task => !isEnded(task))
    const from = Math.min(Math.max(0, firstOpen - Math.floor(cap / 3)), Math.max(0, orchTasks.length - cap))
    const shown = orchTasks.slice(from, from + cap)
    const marks = shown.map(task => {
      const text = <Text {...paint(stateTone(taskState(task.status), ledgerBadge(task.status)))}>{stateGlyph(taskState(task.status), ledgerBadge(task.status))}</Text>
      // A running mark opens its agent's transcript.
      return task.status === 'running' && task.agentId !== undefined ? (
        <Button key={`band-agent-${task.agentId}`} plain onPress={() => quietly($.ui.view({ agentId: task.agentId }))}>
          {text}
        </Button>
      ) : (
        <Box key={`band-mark-${task.id}`}>{text}</Box>
      )
    })
    const finished = orchTasks.filter(isEnded).length
    const tally = `${finished}/${orchTasks.length}`
    const live = orchTasks.filter(task => task.status === 'running')
    const queued = orchTasks.filter(task => task.status === 'queued')
    const waitOn = waitOf(orchTasks, queued)
    const first = live[0]
    const time = first?.startedAt !== undefined ? elapsed(at - first.startedAt) : ''
    const head = first === undefined ? '' : `${first.id} · ${first.role}`
    const full = first === undefined ? '' : `${head} · ${first.objective}`
    // Agents outside the run keep their glyphs and count.
    const workers = workersOf(orchTasks)
    const others = running.filter(row => !isOrchWorker(row, workers))
    const otherIcons = others.map(row => (
      <Button key={`band-agent-${row.id}`} plain onPress={() => quietly($.ui.view({ agentId: row.id }))}>
        <Text {...paint(memberTone(sessions, row.id))}>{`${iconOf('agent', row.status, tick)} `}</Text>
      </Button>
    ))
    const otherWidth = others.length === 0 ? 0 : others.length * 2 + `${others.length} running`.length
    const tails = [
      [live.length > 1 ? `+${live.length - 1} RUNNING` : '', queued.length > 0 ? `${queued.length} QUEUED${waitOn !== undefined ? ` · WAIT ON ${waitOn}` : ''}` : ''],
      [live.length > 1 ? `+${live.length - 1} RUNNING` : '', queued.length > 0 ? `${queued.length} QUEUED` : ''],
      [],
    ].map(parts => parts.filter(part => part !== '').join(' · '))
    const used = (tail: string, withOrch = false) => {
      const parts = [...(withOrch ? [orch.length] : []), shown.length, tally.length + 6, ...(time === '' ? [] : [time.length]), ...(tail === '' ? [] : [tail.length]), ...(otherWidth === 0 ? [] : [otherWidth])]
      return parts.reduce((sum, part) => sum + part, 0) + parts.length - 1
    }
    // The objective is cut first, then the wait, then the queue; the line never wraps.
    const fits = (tail: string) => cols - used(tail) - 1 - 1 >= head.length
    const tail = tails.find(fits) ?? ''
    // The ORCH label goes first: it stays only while the whole objective fits beside it.
    const hasOrch = orch !== '' && cols - used(tails[0] as string, true) - 2 >= full.length
    const name = first === undefined ? '' : fit(full, Math.max(4, cols - used(tail, hasOrch) - 2))

    return (
      <Box flexDirection="row" columnGap={1}>
        {hasOrch && (
          <Button key="band-orch" plain onPress={openPane}>
            {label(orch)}
          </Button>
        )}
        <Box flexShrink={0} flexDirection="row">
          {marks}
        </Box>
        {value(tally, 'tasks')}
        {name !== '' && (
          <Button key="band-step" plain onPress={openPane}>
            <Text {...paint('body')} wrap="truncate-end">{name}</Text>
          </Button>
        )}
        {time !== '' && (
          <Text {...paint('label')} size="caption" tabular>{time}</Text>
        )}
        {tail !== '' && (
          <Button key={name === '' ? 'band-step' : 'band-queue'} plain onPress={openPane}>
            <Text {...paint('label')} size="caption" wrap="truncate-end">{tail}</Text>
          </Button>
        )}
        {others.length > 0 && (
          <Box flexShrink={0} flexDirection="row">
            {otherIcons}
            {label(`${others.length} running`)}
          </Box>
        )}
      </Box>
    )
  }
  const room = cols - width - count.length - 6 - running.length * 2 - 12
  // The ORCH label closes the line, and goes when the step would be cut for it.
  // Every step ticked while a background command runs: the band says what it waits on.
  // Or on a session it started: never `ALL DONE` while one works (ADR-0076).
  const waiting =
    !isDone && current === undefined && own.total > 0 && own.done === own.total && shellsRunning > 0
      ? `${shellsRunning} BACKGROUND RUNNING`
      : !isDone && current === undefined && subs > 0
        ? `${subs} SUB-SESSION${subs === 1 ? '' : 'S'} RUNNING`
        : undefined
  const text = isDone ? 'ALL DONE' : (current ?? waiting ?? '')
  const hasOrch = orch !== '' && room - orch.length - 1 >= text.length
  const step = isDone ? 'ALL DONE' : text !== '' ? fit(text, Math.max(8, room - (hasOrch ? orch.length + 1 : 0))) : ''

  return (
    <Box flexDirection="row">
      {total > 0 && (
        <Box flexShrink={0} flexDirection="row" columnGap={1} marginRight={1}>
          {meter(done, total, width, isDone ? 'primary' : 'accent')}
          {value(count, 'steps')}
        </Box>
      )}
      {step !== '' && (
        <Button key="band-step" plain onPress={openPane}>
          <Text {...paint(isDone ? 'label' : 'body')} wrap="truncate-end">{step}</Text>
        </Button>
      )}
      {running.length > 0 && (
        <Box flexShrink={0} flexDirection="row" marginLeft={total > 0 ? 1 : 0}>
          {icons}
          {label(`${running.length} running`)}
        </Box>
      )}
      {hasOrch && (
        <Box marginLeft={1}>
          <Button key="band-orch" plain onPress={openPane}>
            {label(orch)}
          </Button>
        </Box>
      )}
    </Box>
  )
}

/** The band above the prompt: `drawMeter`, or what the engine draws while a survey holds the band. */
export const registerBand = (on: On) =>
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey) return next(e)

    return (await drawMeter($, e)) ?? next(e)
  })

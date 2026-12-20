import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import { registerBand } from './band'
import {
  alertText,
  assignTones,
  backgroundAdded,
  backgroundEnded,
  backgroundLinked,
  backgroundOwnerEnded,
  backgroundReconciled,
  backgroundStarted,
  backgroundStepped,
  callEnded,
  callStarted,
  endedBadly,
  isActive,
  mainCounted,
  markAlerted,
  mergeListed,
  monitorEventsOf,
  notificationOf,
  recordRun,
  runningText,
  spawnedRow,
  spendOf,
  summarizeCall,
  taskChange,
  tokensOf,
  turnCounted,
  turnEnded,
  turnStarted,
  watchText,
} from './model'
import { askSoon, follow } from './follow'
import { keep, restore, sessionIdOf } from './keep'
import { remember } from './design'
import { PANE, TITLE } from './names'
import { COMPASS_PANE, contributeSessions, renderOutput, renderPane, sizeSessions } from './view'
import type { AgentRow } from '../types'
import type { InFlight } from './model'
import { addSpend } from './price'
import { agentsLine, costLine } from './stats'

// The engine lists a module's $.state reads and writes from the atoms declared
// in that same file, so each module declares the atoms it uses.
const agents = atom({ plugin: 'agent-watch', key: 'agents' } as const, [])
const now = atom({ plugin: 'agent-watch', key: 'now' } as const, 0)
const frame = atom({ plugin: 'agent-watch', key: 'frame' } as const, 0)
const tasks = atom({ plugin: 'agent-watch', key: 'tasks' } as const, [])
const runs = atom({ plugin: 'agent-watch', key: 'runs' } as const, [])
const tones = atom({ plugin: 'agent-watch', key: 'tones' } as const, {})
const background = atom({ plugin: 'agent-watch', key: 'background' } as const, [])
const main = atom({ plugin: 'agent-watch', key: 'main' } as const, {})
// task-orchestrator's ledger, read and never written (types/index.d.ts, the mirror).
const ledger = atom({ plugin: 'task-orchestrator', key: 'ledger' } as const, [])


/** The cost tool as the engine names it (ADR-0078). */
const COST_TOOL = 'mcp__agent-watch__cost'
const COST_TOOL_TEXT =
  "This session's estimated cost and agent usage as a task brief's two lines (ADR-0070): `**Cost**:` and `**Agents**:`, then `Session: <id>`. " +
  'Call it at the end of each session that worked on a task, and at its close: pipe the answer, unchanged, into ' +
  "`python3 <project-workflow>/scripts/brief_cost.py record <brief>`, which keeps one record per session and writes their sum (ADR-0078); calling it again in the same session replaces that session's record. " +
  'Never edit the figures and never write a line where this tool is missing: an unknown cost is no line, not $0. ' +
  'It covers this session only, from when agent-watch loaded: sessions it started and work done elsewhere are not in it.'

/** The brief's two lines, as `/agent-watch cost` prints them (S019.T023). */
const briefLines = async ($: EngineInterface) => {
  const [rows, own, tasksOfOrch, at] = await Promise.all([read($, agents), read($, main), read($, ledger), $.clock.now()])
  return `${costLine(rows, own)}\n${agentsLine(rows, tasksOfOrch, at)}`
}

/** The cost tool's answer: the two lines and this session's id, which `brief_cost.py` keys its record on. */
const costAnswer = async ($: EngineInterface) => {
  const id = sessionIdOf()
  return `${await briefLines($)}${id === undefined ? '' : `\nSession: ${id}`}`
}

/** How often the pane is brought up to date while an agent is active. */
const TICK_MS = 1_000
/** How often a running agent's icon pulses. */
export const FRAME_MS = 400

/** The background tasks brought up to date with the engine's in-flight list, when the event carries one (ADR-0049). */
const reconcile = async ($: EngineInterface, inFlight: readonly InFlight[] | undefined) => {
  if (!Array.isArray(inFlight)) return
  const at = await $.clock.now()
  await update($, background, list => backgroundReconciled(list, inFlight, at)).then(() => keep($))
  await update($, now, () => at)
}

/** The status-line text last set, so the entry is written only when it changes. */
let lastStatus: string | undefined

/** `N agents running` under the prompt, with the session's estimated cost; cleared at zero. */
const syncStatus = async ($: EngineInterface) => {
  const [rows, own] = await Promise.all([read($, agents), read($, main)])
  const spend = rows.reduce((sum, row) => addSpend(sum, spendOf(row)), spendOf(own))
  const text = runningText(rows.filter(row => isActive(row.status)).length, spend)
  if (text !== lastStatus) {
    lastStatus = text
    $.ui.status(text)
  }
}

/**
 * The rows changed by `change`. An agent that just failed or was stopped is
 * toasted once: found inside the updater, which may run twice on a version
 * miss, so the ids are collected in a map. Then each new sub-session gets
 * its tone.
 */
const changeAgents = async ($: EngineInterface, change: (rows: AgentRow[]) => AgentRow[]) => {
  const alerts = new Map<string, AgentRow>()
  await update($, agents, rows => {
    const next = change(rows)
    for (const row of endedBadly(rows, next)) alerts.set(row.id, row)
    return markAlerted(next, alerts.keys())
  })
  for (const row of alerts.values()) $.ui.toast(alertText(row), { timeoutMs: 8_000 })
  await keep($)
  await syncTones($)
}

/** Each new sub-session's tone: a Workflow run, the orchestrator's run, a delegating agent. */
const syncTones = async ($: EngineInterface) => {
  const [rows, all, tasksOfOrch] = await Promise.all([read($, agents), read($, runs), read($, ledger)])
  await update($, tones, held => assignTones(held, rows, all, tasksOfOrch)).then(() => keep($))
}

/** The rows brought up to date with `$.agent.list()`. */
const refresh = async ($: EngineInterface) => {
  const [listed, at] = await Promise.all([$.agent.list(), $.clock.now()])
  await changeAgents($, rows => mergeListed(rows, listed, at))
  await update($, now, () => at)
  await syncStatus($)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    // After a forced reload the atoms are empty: this session's rows come back from the store.
    await restore($).catch(() => undefined)
    // The pane first: a session the desktop app hosts through the SDK reports
    // no person at the prompt, yet draws panes, and with no surface to draw
    // it the pane waits undrawn. `/agents` is a name Claude Code ships, so the
    // command is `/agent-watch`. With no surface attached the open rejects
    // (`no-surface`), and nothing is said (S019.T042).
    void $.ui.open({ id: PANE, title: TITLE }).catch(() => undefined)
    await $.command.register({ name: 'agent-watch', description: 'Open the Agents pane: the subagents of this session', argumentHint: '[cost]' })
    // The same two lines as a tool, so the agent records them at a session's end itself (ADR-0078).
    await $.tool.register({ name: 'cost', description: COST_TOOL_TEXT, inputSchema: { type: 'object', properties: {} }, isDeferred: false }).catch(() => undefined)
    await refresh($).catch(() => undefined)
    // The sessions this one started (ADR-0076): followed from the clock, never awaited here.
    try {
      follow($)
    } catch {
      // Not following leaves the pane drawing this session alone.
    }

    let tick = 0
    $.clock.every(TICK_MS, () => {
      tick++
      void (async () => {
        const [rows, orchTasks, bg] = await Promise.all([read($, agents), read($, ledger), read($, background)])
        // Busy: an agent is active or ended less than a minute ago, the
        // orchestrator holds a task that has not ended, or a background task
        // runs (its elapsed time moves).
        const at = await $.clock.now()
        const isBusy =
          rows.some(row => isActive(row.status) || (row.endedAt ?? 0) > at - 60_000) ||
          orchTasks.some(task => task.status === 'queued' || task.status === 'running') ||
          bg.some(task => task.status === 'running')
        if (isBusy || tick % 10 === 0) await refresh($)
      })().catch(() => undefined)
    })
    // The pulse: the frame moves only while an agent runs, so a still pane
    // is not redrawn.
    $.clock.every(FRAME_MS, () => {
      void (async () => {
        const rows = await read($, agents)
        if (rows.some(row => row.status === 'running')) await update($, frame, n => n + 1)
      })().catch(() => undefined)
    })

    return next(e)
  })

  on('command.run', { command: 'agent-watch' }, async ($, e) => {
    // `cost`: the two lines a task brief keeps at close, ready to paste (S019.T023).
    if (e.args.trim().toLowerCase() === 'cost') return { text: await briefLines($) }
    const { isPlaced } = await $.ui.open({ id: PANE, title: TITLE })
    const rows = await read($, agents)
    const out = {
      isPlaced,
      running: rows.filter(row => isActive(row.status)).length,
      completed: rows.filter(row => row.status === 'completed').length,
      failed: rows.filter(row => row.status === 'failed' || row.status === 'killed').length,
    }

    return { text: remember(watchText(out), out) }
  })

  on('agent.spawn', async ($, e, next) => {
    const ran = await next(e)
    if (ran.deny === undefined && ran.agentId) {
      const at = await $.clock.now()
      const runId = e.workflow?.runId || undefined
      const spawn = { id: ran.agentId, parentId: e.parentAgentId, type: e.subagentType, description: e.description, model: ran.model, runId }
      // A Workflow agent opens its run, which the tool's result names.
      if (runId) await update($, runs, all => recordRun(all, { id: runId, startedAt: at })).then(() => keep($))
      await changeAgents($, rows => spawnedRow(rows, spawn, at))
      await update($, now, () => at)
      await syncStatus($)
    }

    return ran
  })

  on('turn.start', async ($, e, next) => {
    if (e.agentId) {
      const id = e.agentId
      // A subagent its turn ended, woken again: it runs, whatever the list says.
      await changeAgents($, rows => turnStarted(rows, id)).catch(() => undefined)
      await refresh($).catch(() => undefined)
    }

    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const done = await next(e)
    // This session's own turn ended: what it started may have moved, so the app is asked at the next beat (ADR-0076).
    if (!e.agentId) askSoon()
    if (e.agentId) {
      const id = e.agentId
      const tokens = tokensOf(e.usage)
      const model = e.usage?.model
      const at = await $.clock.now()
      // A subagent's end is its turn's: the list lags, or drops it unsaid,
      // and names no Workflow agent at all.
      await changeAgents($, rows => turnEnded(turnCounted(rows, id, tokens, model, e.usage), id, e.reason, at)).catch(() => undefined)
      // Its background commands that die with its final answer end with it.
      await update($, background, list => backgroundOwnerEnded(list, id, at)).then(() => keep($)).catch(() => undefined)
      await refresh($).catch(() => undefined)
    } else if (e.usage) {
      // The main loop's own turn: its spend is the centre's share of the session's cost (S019.T023).
      const usage = e.usage
      await update($, main, held => mainCounted(held, usage)).then(() => keep($)).catch(() => undefined)
      await syncStatus($).catch(() => undefined)
    }

    return done
  })

  // The moment a subagent stops, before the one-second tick would see it;
  // its in-flight list is the session's background work.
  on('classic.SubagentStop', async ($, e, next) => {
    await refresh($).catch(() => undefined)
    await reconcile($, e.background_tasks).catch(() => undefined)

    return next(e)
  })

  // The main loop's turn ended: the engine hands over the background work
  // still in flight, which ends a task that is no longer in it (ADR-0049).
  on('classic.Stop', async ($, e, next) => {
    await reconcile($, e.background_tasks).catch(() => undefined)

    return next(e)
  })

  // A background task's notification names it and how it ended.
  // A Monitor's event (no status, `<event>` lines) is not an end: its `step n/m`
  // lines move the run it reports on (seen live: it arrives here, 2.1.318).
  on('prompt.submit', async ($, e, next) => {
    if (e.origin?.kind === 'task-notification') {
      const said = notificationOf(e.text)
      if (said !== undefined) {
        const at = await $.clock.now()
        await update($, background, list => backgroundEnded(list, said.id, said.word, said.exitCode, at)).then(() => keep($)).catch(() => undefined)
      }
      const events = monitorEventsOf(e.text)
      if (events !== undefined) await update($, background, list => backgroundStepped(list, events.id, events.lines)).then(() => keep($)).catch(() => undefined)
    }

    return next(e)
  })

  // Every loop's task list (TodoWrite, TaskCreate/TaskUpdate, or the desktop
  // app's plan tools): the main loop's is the band's, a subagent's its own,
  // which makes it a session. A Workflow call's result names its run. One
  // hook for every tool: a matcher would make TypeScript expand every
  // connected MCP tool's type, past its depth.
  on('tool.call', async ($, e, next) => {
    if (String(e.tool) === COST_TOOL) return { result: await costAnswer($) }
    const agentId = e.agentId
    // In a subagent's loop: the call in flight is its activity, and counted
    // once it ended, a deny or a throw included.
    if (agentId) {
      const since = await $.clock.now()
      const { tool, detail } = summarizeCall(String(e.tool), e as unknown as Record<string, unknown>)
      await update($, agents, rows => callStarted(rows, agentId, { tool, detail, since })).then(() => keep($)).catch(() => undefined)
    }
    let ran: Awaited<ReturnType<typeof next>>
    try {
      ran = await next(e)
    } finally {
      if (agentId) await update($, agents, rows => callEnded(rows, agentId)).then(() => keep($)).catch(() => undefined)
    }
    if (ran.deny !== undefined || ran.isError) return ran

    const name = String(e.tool)
    // The app's `start_session` started a session: it joins the family at the next beat (ADR-0076).
    if (name.endsWith('start_session')) askSoon()
    // A background shell or monitor opened (its result names its id), or stopped.
    const opened = backgroundStarted(name, e as unknown as Record<string, unknown>, ran.result, agentId, await $.clock.now())
    if (opened !== undefined) {
      // A monitor whose command names a running shell's id reports on that shell.
      await update($, background, list => backgroundAdded(list, backgroundLinked(list, opened))).then(() => keep($))
      return ran
    }
    if (name === 'TaskStop') {
      const stopped = (ran.result as { task_id?: unknown } | undefined)?.task_id
      if (typeof stopped === 'string' && stopped) {
        const at = await $.clock.now()
        await update($, background, list => backgroundEnded(list, stopped, 'killed', undefined, at)).then(() => keep($))
      }
      return ran
    }
    if (name === 'Workflow') {
      const result = ran.result as { runId?: unknown; workflowName?: unknown } | undefined
      if (typeof result?.runId === 'string' && result.runId) {
        const run = { id: result.runId, name: typeof result.workflowName === 'string' ? result.workflowName : undefined, ownerId: agentId, startedAt: await $.clock.now() }
        await update($, runs, all => recordRun(all, run)).then(() => keep($))
        await syncTones($)
      }
      return ran
    }
    const change = taskChange(name, e as unknown as Record<string, unknown>, ran.result)
    if (change === undefined) return ran
    if (agentId) await changeAgents($, rows => rows.map(row => (row.id === agentId ? { ...row, tasks: change(row.tasks ?? []) } : row)))
    else await update($, tasks, change).then(() => keep($))

    return ran
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, renderPane)
  // Compass's pane, after what Compass draws (ADR-0048).
  on('ui.render', { component: 'Pane', requestId: COMPASS_PANE }, contributeSessions)
  on('ui.message', { requestId: COMPASS_PANE }, sizeSessions)
  on('ui.message', { requestId: PANE }, sizeSessions)
  on('ui.render', { component: 'CommandOutput', props: { command: 'agent-watch' } }, async ($, e, next) => renderOutput($, e) ?? next(e))
  registerBand(on)
}

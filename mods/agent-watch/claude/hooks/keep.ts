// The rows mirrored into `$.store`, so a `/reload-plugins --force`, which
// drops the plugin's `$.state` values with its instance, does not lose them.
// A plain reload keeps `$.state` (the engine's types: "plain data that
// survives a hot reload of the plugin's code"); the forced one, seen live on
// 2026-11-06, restarted every row at B01/S01 while the app still listed the
// background tasks. Write-through on each change, and only when the rows
// changed; restored at `session.start` when the atoms are empty, from this
// session's own key, never from another session's.
//
// The store is the plugin's, shared by every session that loads it, so each
// session keeps its rows under a key of its own (`agent-watch:rows:<session
// id>`, TASK-0250): under one shared key the last session to write won, and a
// forced reload in the other found nothing of its own (seen live 2026-11-07,
// two desktop sessions loading the mod from one checkout). Keys that have not
// been written for a week are deleted at `session.start`.
//
// A session also keeps the app's id for itself beside its rows (`hostId`,
// ADR-0076), and the part of task-orchestrator's run its tree reads (`ledger`,
// `policy`): the pane of the session that started it joins them by that id and
// draws them as a sub-session. A session's rows are written by that session
// alone; a parent that is open renews a sub-session's rows older than a day
// with a versioned write, so a sub-session's own write always wins.
import { atom, read, update } from 'claude-code'
import type { EngineInterface } from 'claude-code'

import type { AgentRow, BackgroundTask, MainSpent, OrchPolicy, OrchTask, Task, WorkflowRun } from '../types'

// The engine lists a module's $.state reads and writes from the atoms declared
// in that same file, so each module declares the atoms it uses.
const agents = atom({ plugin: 'agent-watch', key: 'agents' } as const, [])
const tasks = atom({ plugin: 'agent-watch', key: 'tasks' } as const, [])
const runs = atom({ plugin: 'agent-watch', key: 'runs' } as const, [])
const tones = atom({ plugin: 'agent-watch', key: 'tones' } as const, {})
const background = atom({ plugin: 'agent-watch', key: 'background' } as const, [])
const main = atom({ plugin: 'agent-watch', key: 'main' } as const, {})
// task-orchestrator's run, read and never written (types/index.d.ts, the mirror).
const ledger = atom({ plugin: 'task-orchestrator', key: 'ledger' } as const, [])
const policy = atom({ plugin: 'task-orchestrator', key: 'policy' } as const, 'balanced')

/** The store key 0.11.2 to 0.12.0 kept every session's rows under, one for all; read once more for this session's own rows, then removed. */
export const STORE_ROWS = 'agent-watch:rows'

/** The store key a session keeps its rows under. */
export const rowsKey = (id: string): string => `${STORE_ROWS}:${id}`

/** How long a session's kept rows outlive their last write before `session.start` deletes them. */
export const KEEP_MS = 7 * 24 * 60 * 60 * 1000

/** How long a started session's kept rows may stand before a parent that is open renews them (ADR-0076): a day, so the week's expiry never takes a session that is still in someone's pane. */
export const RENEW_MS = 24 * 60 * 60 * 1000

/** What the store holds: the session the rows belong to, when they were last written, and the rows. */
export type KeptRows = {
  sessionId: string
  /** The app's id of the session (`local_<uuid>`), what `startedBy` names; absent on rows 0.15.1 or earlier wrote, and where the app gives none. */
  hostId?: string
  /** The clock when the rows were last written; absent on rows 0.12.0 or earlier wrote. */
  savedAt?: number
  agents: AgentRow[]
  tasks: Task[]
  runs: WorkflowRun[]
  tones: Record<string, number>
  background: BackgroundTask[]
  /** The main loop's spend; absent on rows 0.13.6 or earlier wrote. */
  main?: MainSpent
  /** task-orchestrator's ledger and policy, the fields the tree reads; absent on rows 0.15.1 or earlier wrote. */
  ledger?: OrchTask[]
  policy?: OrchPolicy
}

/**
 * A ledger task as the rows keep it: only the fields the mirror (`OrchTask`)
 * names. task-orchestrator's own task carries more (its prompt, its report, its
 * allowed files, its notes), none of which a parent's pane reads, and the store
 * holds every session's rows in 4 MiB. A field the task lacks is left out.
 */
export const orchTaskOf = (task: OrchTask): OrchTask => {
  const out: Record<string, unknown> = {}
  for (const key of ['id', 'role', 'objective', 'deps', 'status', 'requested', 'observed', 'agentId', 'priorAgentIds', 'runAs', 'sessionId', 'createdAt', 'startedAt', 'endedAt'] as const) {
    if (task[key] !== undefined) out[key] = task[key]
  }
  return out as OrchTask
}

/** This session's id, read once at `session.start`; unset, nothing is kept. */
let sessionId: string | undefined
/** The app's id for this session, read once at `session.start`; unset where the app gives none. */
let hostId: string | undefined
/** The app's id for this session, as `restore` read it. */
export const hostIdOf = (): string | undefined => hostId
/** This session's id, as `restore` read it: the cost tool names it, so a brief records each session once (ADR-0078). */
export const sessionIdOf = (): string | undefined => sessionId

/** The JSON last written, its time left out, so an unchanged set of rows costs no store write. */
let lastKept: string | undefined

const isKept = (value: unknown): value is KeptRows =>
  typeof value === 'object' && value !== null && typeof (value as KeptRows).sessionId === 'string' &&
  Array.isArray((value as KeptRows).agents) && Array.isArray((value as KeptRows).tasks) && Array.isArray((value as KeptRows).runs) &&
  Array.isArray((value as KeptRows).background) && typeof (value as KeptRows).tones === 'object' && (value as KeptRows).tones !== null

async function rowsOf($: EngineInterface) {
  const [a, t, r, o, b, m, l, p] = await Promise.all([read($, agents), read($, tasks), read($, runs), read($, tones), read($, background), read($, main), read($, ledger), read($, policy)])
  return { agents: a, tasks: t, runs: r, tones: o, background: b, main: m, ledger: l, policy: p }
}

type Rows = Awaited<ReturnType<typeof rowsOf>>
const isEmpty = (rows: Rows) => rows.agents.length === 0 && rows.tasks.length === 0 && rows.runs.length === 0 && rows.background.length === 0 && Object.keys(rows.tones).length === 0 && rows.main.usage === undefined
/** What there is to write: the rows, or a ledger a run left, which a parent's pane draws. */
const isBare = (rows: Rows) => isEmpty(rows) && rows.ledger.length === 0

/** The rows as compared between writes: their time left out. */
const textOf = (kept: KeptRows) =>
  JSON.stringify({ sessionId: kept.sessionId, hostId: kept.hostId, agents: kept.agents, tasks: kept.tasks, runs: kept.runs, tones: kept.tones, background: kept.background, main: kept.main, ledger: kept.ledger, policy: kept.policy })

/** When kept rows were last written: `savedAt`, else (rows 0.12.0 or earlier wrote) the latest start or end among them. */
const lastWrittenOf = (kept: KeptRows): number =>
  kept.savedAt ??
  Math.max(0, ...[...kept.agents, ...kept.background].flatMap(row => [row.startedAt, row.endedAt ?? 0]), ...kept.runs.map(run => run.startedAt))

/** Mirrors the rows into this session's key when they changed since the last write. */
export async function keep($: EngineInterface): Promise<void> {
  if (sessionId === undefined) return
  const rows = await rowsOf($)
  // Nothing yet, nothing written: an idle session's start costs no store write.
  if (lastKept === undefined && isBare(rows)) return
  // The orchestrator's run is kept only while there is one, so a session that never used it writes what 0.15.1 did, and the app's id.
  const { ledger: all, policy: mode, ...own } = rows
  const run = all.map(orchTaskOf)
  const kept: KeptRows = { sessionId, ...(hostId === undefined ? {} : { hostId }), ...own, ...(run.length === 0 ? {} : { ledger: run, policy: mode }) }
  const text = textOf(kept)
  if (text === lastKept) return
  lastKept = text
  const savedAt = await $.clock.now().catch(() => undefined)
  await $.store.set(rowsKey(sessionId), savedAt === undefined ? kept : { ...kept, savedAt }).catch(() => undefined)
}

/**
 * The kept rows of other sessions not written for `KEEP_MS`, deleted; the
 * shared key 0.12.0 and earlier wrote goes by the same age. A key that is
 * not kept rows is left alone.
 */
async function prune($: EngineInterface, own: string): Promise<void> {
  const at = await $.clock.now()
  const keys = await $.store.keys()
  for (const key of keys) {
    if (key === rowsKey(own) || (key !== STORE_ROWS && !key.startsWith(`${STORE_ROWS}:`))) continue
    const held = await $.store.get(key).catch(() => undefined)
    if (isKept(held) && at - lastWrittenOf(held) > KEEP_MS) await $.store.delete(key).catch(() => undefined)
  }
}

/**
 * At `session.start`: reads this session's id, and fills the atoms from the
 * store when they are all empty: from this session's own key, else from the
 * shared key 0.12.0 and earlier wrote when it holds this session's rows (then
 * removed). Then deletes other sessions' rows not written for a week.
 * Returns whether rows were restored.
 */
export async function restore($: EngineInterface): Promise<boolean> {
  sessionId = await $.session.id().catch(() => undefined)
  hostId = (await $.env.get('CLAUDE_CODE_HOST_SESSION_ID').catch(() => undefined)) || undefined
  lastKept = undefined
  if (sessionId === undefined) return false
  const own = sessionId
  const restored = await restoreFrom($, own)
  await rejoin($, own).catch(() => undefined)
  await prune($, own).catch(() => undefined)
  return restored
}

/**
 * Rows this session kept before the app's id was written beside them carry
 * none, and the session above it could not join them: written again now, from
 * the atoms (a reload is enough to join), so their time is the moment of this
 * start.
 */
async function rejoin($: EngineInterface, own: string): Promise<void> {
  if (hostId === undefined) return
  const held = await $.store.get(rowsKey(own)).catch(() => undefined)
  if (!isKept(held) || held.sessionId !== own || held.hostId === hostId) return
  lastKept = undefined
  await keep($)
}

/** The store keys that hold a session's kept rows (every session's, this one's too). */
export async function keptKeys($: EngineInterface): Promise<string[]> {
  return (await $.store.keys()).filter(key => key.startsWith(`${STORE_ROWS}:`))
}

/** What the store holds under each of `keys`, read in parallel: the kept rows, or undefined where a key holds none or a read fails. */
export async function readKept($: EngineInterface, keys: readonly string[]): Promise<{ key: string; rows?: KeptRows }[]> {
  return Promise.all(
    keys.map(async key => {
      const held = await $.store.get(key).catch(() => undefined)
      return isKept(held) ? { key, rows: held } : { key }
    }),
  )
}

/**
 * Writes a started session's kept rows again with the time `at`, but only if
 * the key still stands as it was read: a write of its own, which carries no
 * `ifVersion`, always wins, so a renewal can never overwrite one. A store that
 * refuses leaves the rows as they were.
 */
export async function renew($: EngineInterface, id: string, at: number): Promise<void> {
  const key = rowsKey(id)
  const held = await $.store.get(key, { isVersioned: true }).catch(() => undefined)
  if (held === undefined || !isKept(held.value) || held.version === 0) return
  await $.store.set(key, { ...held.value, savedAt: at }, { ifVersion: held.version }).catch(() => undefined)
}

async function restoreFrom($: EngineInterface, own: string): Promise<boolean> {
  const mine = await $.store.get(rowsKey(own)).catch(() => undefined)
  const shared = isKept(mine) ? undefined : await $.store.get(STORE_ROWS).catch(() => undefined)
  const held = isKept(mine) && mine.sessionId === own ? mine : isKept(shared) && shared.sessionId === own ? shared : undefined
  if (held === undefined) return false
  if (!isEmpty(await rowsOf($))) return false
  await update($, agents, () => held.agents)
  await update($, tasks, () => held.tasks)
  await update($, runs, () => held.runs)
  await update($, tones, () => held.tones)
  await update($, background, () => held.background)
  await update($, main, () => held.main ?? {})
  lastKept = textOf(held)
  // Rows found under the shared key move to this session's own.
  if (held !== mine) {
    await $.store.set(rowsKey(own), held).catch(() => undefined)
    await $.store.delete(STORE_ROWS).catch(() => undefined)
  }
  return true
}

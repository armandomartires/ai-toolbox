// The sessions a session started (ADR-0076): pure logic, no `$`. The app's list
// says who started whom (`startedBy`), the store says what each one did
// (`keep.ts`'s rows, joined by the app's session id); this module reads the
// first, joins the second, and composes each member's own tree under its
// parent's, so the Sessions panel draws them in one tree. `follow.ts` is the
// part that holds `$`.
import type { AgentRow as KeptAgentRow, FamilyMember, OrchTask as KeptOrchTask } from '../types'
import { drawnBackground, isActive, outcomeOf, sessionTree } from './sessions'
import type { AgentRow, Member, SessionInput, SessionNode } from './sessions'
import type { KeptRows } from './keep'
import type { Status } from './design'

export type ListedSession = {
  id: string
  title: string
  startedBy?: string
  state?: string
  isRunning: boolean
  isLive: boolean
  isArchived: boolean
  lastActivityAt?: number
}

const NONE = 'no other sessions found'
const DEPTH_MAX = 32
const isText = (value: unknown): value is string => typeof value === 'string' && value !== ''

const timeOf = (value: unknown): number | undefined => {
  if (typeof value === 'number' && Number.isFinite(value)) return value
  const parsed = typeof value === 'string' ? Date.parse(value) : Number.NaN
  return Number.isNaN(parsed) ? undefined : parsed
}

/** `list_sessions`' text: a JSON array, or `No other sessions found.`; anything else is no answer (undefined). Never throws. */
export const parseSessions = (text: unknown): ListedSession[] | undefined => {
  if (typeof text !== 'string') return undefined
  const trimmed = text.trim()
  if (trimmed.replace(/\.$/, '').toLowerCase() === NONE) return []
  let parsed: unknown
  try {
    parsed = JSON.parse(trimmed)
  } catch {
    return undefined
  }
  if (!Array.isArray(parsed)) return undefined
  const out: ListedSession[] = []
  for (const one of parsed as unknown[]) {
    if (typeof one !== 'object' || one === null) continue
    const row = one as Record<string, unknown>
    if (!isText(row.sessionId)) continue
    out.push({
      id: row.sessionId,
      title: typeof row.title === 'string' ? row.title : '',
      startedBy: isText(row.startedBy) ? row.startedBy : undefined,
      state: isText(row.state) ? row.state : undefined,
      isRunning: row.isRunning === true,
      isLive: row.live === true,
      isArchived: row.isArchived === true,
      lastActivityAt: timeOf(row.lastActivityAt),
    })
  }
  return out
}

/** Every session `host` started, directly or through another: breadth-first by `startedBy`, each once (a cycle ends), the host's own ancestors never. */
export const descendantsOf = (host: string, listed: readonly ListedSession[]): ListedSession[] => {
  const byId = new Map(listed.map(one => [one.id, one] as const))
  const ancestors = new Set<string>()
  for (let at = byId.get(host)?.startedBy; at !== undefined && !ancestors.has(at) && ancestors.size < DEPTH_MAX; at = byId.get(at)?.startedBy) ancestors.add(at)
  const seen = new Set<string>([host])
  const out: ListedSession[] = []
  let level = [host]
  for (let depth = 0; level.length > 0 && depth < DEPTH_MAX; depth++) {
    const next: string[] = []
    for (const one of listed) {
      if (one.startedBy === undefined || !level.includes(one.startedBy) || seen.has(one.id) || ancestors.has(one.id)) continue
      seen.add(one.id)
      out.push(one)
      next.push(one.id)
    }
    level = next
  }
  return out
}

/** The listed sessions joined to kept rows by `hostId`; several engine ids sharing one (after `/clear`): newest `savedAt` wins; none: no figures. */
export const joinRows = (listed: readonly ListedSession[], kept: readonly KeptRows[]): FamilyMember[] =>
  listed.map(one => {
    const mine = kept.filter(rows => rows.hostId === one.id).sort((a, b) => (b.savedAt ?? 0) - (a.savedAt ?? 0))[0]
    const { hostId: _, ...rows } = mine ?? ({} as KeptRows)
    return {
      id: one.id,
      startedBy: one.startedBy ?? '',
      title: one.title,
      state: one.state ?? (one.isRunning ? 'working' : undefined),
      isLive: one.isLive || one.isRunning,
      isArchived: one.isArchived,
      ...(one.lastActivityAt === undefined ? {} : { lastActivityAt: one.lastActivityAt }),
      ...(mine === undefined ? {} : { rows }),
    }
  })

/** The state a sub-session is drawn in (ADR-0076): failed fails, archived is done, one that is not live idles whatever its last state word was, then working runs, needs_input is the caution badge, any other idles. */
export const stateOf = (member: Pick<FamilyMember, 'state' | 'isArchived' | 'isLive'>): { status: string; badge?: { status: Status; word: string }; isActive: boolean } => {
  if (member.state === 'failed') return { status: 'failed', badge: outcomeOf('failed'), isActive: false }
  if (member.isArchived) return { status: 'completed', isActive: false }
  if (!member.isLive) return { status: 'idle', isActive: true }
  if (member.state === 'needs_input') return { status: 'idle', badge: { status: 'caution', word: 'NEEDS YOU' }, isActive: true }
  if (member.state === 'working') return { status: 'running', isActive: true }
  return { status: 'idle', isActive: true }
}

/** How many sub-sessions work now. */
export const runningSubSessions = (family: readonly FamilyMember[]) => family.filter(member => stateOf(member).status === 'running').length

/** What runs below this session: the agents and background tasks of every sub-session's rows, and each sub-session that works. */
export const familyRunning = (family: readonly FamilyMember[]): number =>
  family.reduce((sum, member) => {
    const input = inputOf(member)
    return sum + (stateOf(member).status === 'running' ? 1 : 0) + input.rows.filter(row => row.status === 'running').length + drawnBackground(input.background ?? []).filter(task => task.status === 'running').length
  }, 0)

/**
 * A ledger without the tasks that ran as a session drawn in this tree
 * (`runAs: 'session'`, its `sessionId` a family member's): that session's own
 * figures are drawn under it, so its ORCH task would count it twice.
 */
const withoutDrawn = <T extends { runAs?: string; sessionId?: string }>(ledger: readonly T[], drawn: ReadonlySet<string> | undefined): T[] =>
  drawn === undefined ? [...ledger] : ledger.filter(task => !(task.runAs === 'session' && task.sessionId !== undefined && drawn.has(task.sessionId)))

/** One started session's tree input; in a session that is not live, rows still marked running are drawn stopped, at the app's last activity (else when its rows were last written). `drawn` names the sessions drawn in the tree. */
export const inputOf = (member: FamilyMember, drawn?: ReadonlySet<string>): SessionInput => {
  const kept = member.rows
  if (kept === undefined) return { rows: [], runs: [], tones: {}, tasks: [], ledger: [] }
  const at = member.lastActivityAt ?? kept.savedAt
  const isStopped = !member.isLive
  return {
    rows: isStopped ? kept.agents.map((row): AgentRow => (isActive(row.status) ? { ...row, status: 'killed', endedAt: row.endedAt ?? at } : row)) : kept.agents,
    runs: kept.runs,
    tones: kept.tones,
    tasks: kept.tasks,
    ledger: isStopped ? withoutDrawn(kept.ledger ?? [], drawn).map(task => (task.status === 'queued' || task.status === 'running' ? { ...task, status: 'cancelled' as const, endedAt: task.endedAt ?? at } : task)) : withoutDrawn(kept.ledger ?? [], drawn),
    policy: kept.policy,
    background: isStopped ? kept.background.map(task => (task.status === 'running' ? { ...task, status: 'killed' as const, endedAt: task.endedAt ?? at } : task)) : kept.background,
  }
}

const treeOf = (member: FamilyMember, depth: number, drawn: ReadonlySet<string>): SessionNode[] => {
  const own = sessionTree(inputOf(member, drawn))
  const head = own[0]
  const prefix = `${member.id}:`
  const state = stateOf(member)
  const foreign = (one: Member): Member => ({ ...one, key: `${prefix}${one.key}`, agentId: undefined })
  const root: SessionNode = {
    key: member.id,
    kind: 'session',
    name: member.title.trim() || 'untitled session',
    depth,
    isActive: state.isActive,
    status: state.status,
    endedAt: state.isActive ? undefined : member.lastActivityAt,
    badge: state.badge,
    progress: head?.progress ?? { done: 0, total: 0, unit: 'AGENTS' },
    running: (head?.running ?? []).map(foreign),
    completed: (head?.completed ?? []).map(foreign),
    spent: member.rows?.main,
  }
  const rest = own.slice(1).map((node): SessionNode => ({ ...node, key: `${prefix}${node.key}`, depth: depth + node.depth, agentId: undefined, running: node.running.map(foreign), completed: node.completed.map(foreign) }))
  return [root, ...rest]
}

/** This session's tree, then each started session's own tree and its started sessions in turn, depth-first. With no family: `sessionTree(input)` itself. */
export const familyTree = (input: SessionInput, family: readonly FamilyMember[]): SessionNode[] => {
  if (family.length === 0) return sessionTree(input)
  const ids = new Set(family.map(member => member.id))
  const own = sessionTree({ ...input, ledger: withoutDrawn(input.ledger, ids) })
  const kidsOf = (parent: string | undefined) =>
    family
      .filter(member => (parent === undefined ? !ids.has(member.startedBy) : member.startedBy === parent))
      // By id, so a state change moves no row, arc or S code (the sunburst orders its sessions by the same key).
      .sort((a, b) => a.id.localeCompare(b.id))
  const out = [...own]
  const seen = new Set<string>()
  const add = (member: FamilyMember, depth: number) => {
    if (seen.has(member.id) || depth > DEPTH_MAX) return
    seen.add(member.id)
    out.push(...treeOf(member, depth, ids))
    for (const kid of kidsOf(member.id)) add(kid, depth + 1)
  }
  for (const member of kidsOf(undefined)) add(member, 1)
  return out
}

/** This session's ledger without the tasks that ran as a session drawn in `family`: the ORCH node leaves them out, and so does AGENT TYPES. */
export const drawnLedger = <T extends { runAs?: string; sessionId?: string }>(ledger: readonly T[], family: readonly FamilyMember[]): T[] =>
  family.length === 0 ? [...ledger] : withoutDrawn(ledger, new Set(family.map(member => member.id)))

/** Every sub-session's agent rows and ledger, as `inputOf` draws them (a task run as a drawn session left out), for the AGENT TYPES section. */
export const familyRows = (family: readonly FamilyMember[]) => {
  const drawn = new Set(family.map(member => member.id))
  return {
    // The kept rows with a status changed at most: every field they came with is still there, as the row type of `../types` has them.
    rows: family.flatMap(member => inputOf(member, drawn).rows) as KeptAgentRow[],
    ledger: family.flatMap(member => [...inputOf(member, drawn).ledger]) as KeptOrchTask[],
  }
}

// The Sessions tree as a status sunburst (TASK-0199): pure geometry and drawing,
// no `$`. `arcs` lays the tree out in turns (0..1), each node splitting its span
// equally among its children, and rolls steps, tokens and time up the tree;
// `sunburstSvg` draws it for the surfaces that carry `Svg`; `sunburstCells`
// rasterises it into braille cells for the terminal's `Raster`.
import { familyTree } from './family'
import { isActive, tokensText } from './sessions'
import { NO_SPEND, addSpend, spendOf } from './price'
import type { Spend } from './price'
import type { Member, SessionInput, SessionNode } from './sessions'
import type { FamilyMember } from '../types'
import { SVG_OPACITY, hms } from './design'
import type { Role } from './design'

export type Arc = {
  key: string
  /** The ring: 0 is the centre disc (this session), 1 the first ring out. */
  depth: number
  /** Turns from the top, clockwise: 0 to 1. */
  start: number
  end: number
  /** The state's role (`stateTone`), which the table beside the chart paints in; the chart is monochrome and shows the state by shape. Ownership is shown by containment. */
  tone: Role
  status: string
  label: string
  /** The bare name, without the state word. */
  name: string
  /** The short code the graph shows in its sector: a ledger task's id (`T1`), an agent `A01`, a background task `B01`, a sub-session `S01`, a "+N" arc `+N`; empty for the centre. */
  code: string
  /** The glyph of its state (`stateGlyph`). */
  glyph: string
  kind: 'session' | 'member'
  /** The arc it sits in; none for the centre. */
  parent?: string
  badge?: { status: string; word: string }
  /** Steps done of steps in all, rolled up from its children. */
  progress: { done: number; total: number }
  tokens: number
  /** What it and everything under it spent at list prices (S019.T023). */
  spend: Spend
  /** The model its own loop ran on: an agent's, the main loop's for the centre; none for a run, the ORCH session or a ledger task with no agent. */
  model?: string
  /** Milliseconds: its own span, or the longest of its children when it has no start. */
  duration: number
  /** The arc a row press selected: outlined in full-strength `currentColor`, the widest stroke. */
  selected?: boolean
  /** A session arc that is itself a delegating agent: it counts among the agents like a member. */
  agent?: boolean
  /** A session this one started through the app (ADR-0076): its arc holds everything it owns and started, its own share is what the centre's roll-up less these. */
  isStarted?: true
  /** A member that is a background task (ADR-0049): not an agent. */
  background?: true
  /** The "+N" arc of a capped session: how many members it stands for, how many of them run or failed, and how many of those are background tasks. */
  hidden?: { count: number; running: number; failed: number; background: number; backgroundRunning: number }
}

/** What `arcs` and the drawings take beyond the tree: the selected arc's key, and the clock a running span ends at. */
export type Opts = { selected?: string; now?: number; main?: { model?: string; usd?: number; unpricedTurns?: number } }

/** Members drawn in all; past it each session's rest is one "+N" arc. */
const MEMBER_CAP = 160
const LABEL_MAX = 90

type Kind = 'running' | 'done' | 'failed' | 'blocked' | 'queued' | 'idle' | 'stopped'

/** The state a status and badge stand for: a critical badge fails, caution blocks, offline stops. */
export const stateKind = (status: string, badge?: { status: string }): Kind =>
  badge?.status === 'critical' ? 'failed'
  : badge?.status === 'caution' ? 'blocked'
  : badge?.status === 'offline' ? 'stopped'
  : status === 'running' ? 'running'
  : status === 'failed' ? 'failed'
  : status === 'blocked' || status === 'partial' ? 'blocked'
  : status === 'killed' || status === 'stopped' || status === 'cancelled' ? 'stopped'
  : status === 'idle' ? 'idle'
  : status === 'queued' || isActive(status) ? 'queued'
  : 'done'

const TONE: Record<Kind, Role> = { running: 'accent', done: 'primary', failed: 'critical', blocked: 'caution', queued: 'label', idle: 'label', stopped: 'label' }
const GLYPH: Record<Kind, string> = { running: '●', done: '■', failed: '◆', blocked: '▲', queued: '□', idle: '□', stopped: '○' }

const WORDS: Record<Kind, string> = { running: 'RUNNING', done: 'DONE', failed: 'FAILED', blocked: 'BLOCKED', queued: 'QUEUED', idle: 'IDLE', stopped: 'STOPPED' }
/** The word of a state, one vocabulary for the chart, the table and the legend: its badge's when it has one (PARTIAL, CANCELLED), else its kind's. */
export const stateWord = (status: string, badge?: { status?: string; word?: string }): string =>
  (badge?.word ?? WORDS[stateKind(status, badge as { status: string } | undefined)]).toUpperCase()
const wordOf = stateWord

/** The role a state is drawn in: never `positive` (a positive change) nor `series`. */
export const stateTone = (status: string, badge?: { status: string }): Role => TONE[stateKind(status, badge)]
/** The glyph a state carries beside its word. */
export const stateGlyph = (status: string, badge?: { status: string }): string => GLYPH[stateKind(status, badge)]

type Struct = { node: SessionNode; members: Member[]; hidden: Member[]; kids: Struct[]; moreRunning: number; moreFailed: number; moreBackground: number; moreBackgroundRunning: number }
type Roll = { done: number; total: number; tokens: number; spend: Spend; duration: number }

/** A stable order: ledger tasks by id, then agents by start; a status change moves none. */
const stable = (members: Member[]) =>
  members.slice().sort((a, b) => {
    if ((a.taskId !== undefined) !== (b.taskId !== undefined)) return a.taskId !== undefined ? -1 : 1
    if (a.taskId !== undefined && b.taskId !== undefined) return a.taskId.localeCompare(b.taskId, undefined, { numeric: true })
    return (a.startedAt ?? Infinity) - (b.startedAt ?? Infinity) || a.key.localeCompare(b.key)
  })

/** A label as text: XML-illegal control characters out, cut by code points so a surrogate pair is never split. */
const clip = (text: string) => Array.from(text.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/g, '')).slice(0, LABEL_MAX).join('')


/** The tree's flat, depth-first list as a hierarchy. */
const nest = (tree: readonly SessionNode[]): Struct | undefined => {
  if (tree.length === 0) return undefined
  let at = 0
  const take = (): Struct => {
    const node = tree[at++]!
    const out: Struct = { node, members: stable([...node.running, ...node.completed]), hidden: [], kids: [], moreRunning: 0, moreFailed: 0, moreBackground: 0, moreBackgroundRunning: 0 }
    while (at < tree.length && tree[at]!.depth > node.depth) out.kids.push(take())
    // Sub-sessions by start then key, so one ending or another starting moves no arc.
    out.kids.sort((a, b) => (a.node.startedAt ?? Infinity) - (b.node.startedAt ?? Infinity) || a.node.key.localeCompare(b.node.key))
    return out
  }
  return take()
}

const flatten = (s: Struct): Struct[] => [s, ...s.kids.flatMap(flatten)]

/** The outermost arcs under a session: its members and "+N" arc, and what its sub-sessions hold; a session with nothing under it is one itself. */
const leavesOf = (s: Struct): number => Math.max(1, s.members.length + (s.hidden.length > 0 ? 1 : 0) + s.kids.reduce((sum, kid) => sum + leavesOf(kid), 0))

const two = (n: number) => String(n).padStart(2, '0')

/**
 * The graph's short codes, fixed before any cap hides a member so that a
 * status or token change, or an agent ending, moves none: a ledger task keeps
 * its id; a background task is `B01`, `B02`… and any other member `A01`,
 * `A02`… by start (then key) within its own session; a sub-session is `S01`, `S02`… by start (then key) across the tree.
 */
const codesOf = (all: Struct[]): Map<string, string> => {
  const codes = new Map<string, string>()
  const byStart = (a: { startedAt?: number; key: string }, b: { startedAt?: number; key: string }) =>
    (a.startedAt ?? Infinity) - (b.startedAt ?? Infinity) || a.key.localeCompare(b.key)
  for (const s of all) {
    let at = 0
    for (const m of s.members.filter(m => m.taskId === undefined && m.background === undefined).sort(byStart)) codes.set(m.key, `A${two(++at)}`)
    let bg = 0
    for (const m of s.members.filter(m => m.background !== undefined).sort(byStart)) codes.set(m.key, `B${two(++bg)}`)
    for (const m of s.members) if (m.taskId !== undefined) codes.set(m.key, m.taskId)
  }
  let at = 0
  for (const s of all.filter(s => s.node.kind !== 'main').sort((a, b) => byStart(a.node, b.node))) codes.set(s.node.key, `S${two(++at)}`)
  return codes
}

const span = (start: number | undefined, end: number | undefined, now: number | undefined) =>
  start === undefined ? 0 : Math.max(0, (end ?? now ?? start) - start)

/**
 * A member's steps: its task list, a background run's reported steps, else
 * 0/1 while it runs or waits and 1/1 once ended. One that ended done counts
 * every step done, whatever its list was left at; one that failed or stopped
 * keeps the count it reached.
 */
const memberRoll = (m: Member, now: number | undefined): Roll => {
  const tasks = m.row?.tasks
  const own = tasks !== undefined && tasks.length > 0
  const reported = m.background?.steps
  const ended = stateKind(m.status, m.badge) !== 'running' && !m.isActive && !isActive(m.status)
  const total = own ? tasks.length : reported !== undefined ? reported.total : 1
  const isDone = ended && stateKind(m.status, m.badge) === 'done'
  return {
    done: isDone ? total : own ? tasks.filter(t => t.status === 'completed').length : reported !== undefined ? reported.done : ended ? 1 : 0,
    total,
    tokens: m.row?.tokens ?? 0,
    spend: spendOf(m.row),
    duration: span(m.startedAt ?? m.row?.startedAt, m.endedAt ?? m.row?.endedAt, now),
  }
}

const sum = (rolls: Roll[]): Roll => ({
  done: rolls.reduce((a, r) => a + r.done, 0),
  total: rolls.reduce((a, r) => a + r.total, 0),
  tokens: rolls.reduce((a, r) => a + r.tokens, 0),
  spend: rolls.reduce((a, r) => addSpend(a, r.spend), NO_SPEND),
  duration: Math.max(0, ...rolls.map(r => r.duration)),
})

/**
 * The sunburst's arcs, in the tree's order. The centre disc is this session
 * and spans the turn; a node splits its span equally among its children (its
 * members, a capped session's "+N", then its sub-sessions), so an arc's size
 * never depends on how much sits below it. A session at tree depth d is an arc
 * on ring d, its members on ring d+1. An arc's state shows in the table by its role, in the chart by its shape.
 */
export const arcs = (tree: readonly SessionNode[], opts: Opts = {}): Arc[] => {
  const root = nest(tree)
  if (root === undefined) return [{ key: 'main', depth: 0, start: 0, end: 1, tone: stateTone('idle'), status: 'idle', label: 'THIS SESSION', name: 'THIS SESSION', glyph: stateGlyph('idle'), code: '', kind: 'session', progress: { done: 0, total: 0 }, tokens: 0, spend: spendOf(opts.main), model: opts.main?.model, duration: 0, selected: opts.selected === 'main' }]
  const all = flatten(root)
  const hasStarted = all.some(s => s.node.kind === 'session')
  const codes = codesOf(all)
  const total = all.reduce((n, s) => n + s.members.length, 0)
  if (total > MEMBER_CAP) {
    const each = Math.max(1, Math.floor(MEMBER_CAP / all.length))
    for (const s of all) if (s.members.length > each) {
      // Running members are kept first, then the rest in the stable order; drawn in it.
      const keep = new Set([...s.members.filter(m => m.status === 'running'), ...s.members.filter(m => m.status !== 'running')].slice(0, each - 1))
      s.hidden = s.members.filter(m => !keep.has(m))
      s.moreRunning = s.hidden.filter(m => m.status === 'running').length
      s.moreFailed = s.hidden.filter(m => stateKind(m.status, m.badge) === 'failed').length
      s.moreBackground = s.hidden.filter(m => m.background !== undefined).length
      s.moreBackgroundRunning = s.hidden.filter(m => m.background !== undefined && m.status === 'running').length
      s.members = s.members.filter(m => keep.has(m))
    }
  }

  const rolled = new Map<Struct, Roll>()
  const roll = (s: Struct): Roll => {
    const known = rolled.get(s)
    if (known !== undefined) return known
    const parts = [...s.members, ...s.hidden].map(m => memberRoll(m, opts.now)).concat(s.kids.map(roll))
    // A session's own task list counts beside what sits below it, so the centre holds the band's steps too, and so does a started session's.
    const hasList = s.node.kind === 'main' || s.node.kind === 'session'
    if (parts.length > 0 && hasList && s.node.progress?.unit === 'STEPS') parts.push({ done: s.node.progress.done, total: s.node.progress.total, tokens: 0, spend: NO_SPEND, duration: 0 })
    // What a session's own loop spent: a delegating agent's row, the main loop's turns for the centre, a started session's own main loop's the same way.
    const ownSpend = s.node.kind === 'agent' ? spendOf(s.node.row) : s.node.kind === 'main' ? spendOf(opts.main) : s.node.kind === 'session' ? spendOf(s.node.spent) : NO_SPEND
    let out: Roll
    if (parts.length > 0) {
      const added = sum(parts)
      out = { ...added, tokens: added.tokens + (s.node.kind === 'agent' ? s.node.row?.tokens ?? 0 : 0), spend: addSpend(added.spend, ownSpend) }
    } else if (hasList) {
      out = { done: s.node.progress.done, total: s.node.progress.total, tokens: 0, spend: ownSpend, duration: 0 }
    } else {
      const own = memberRoll({ key: s.node.key, label: s.node.name, status: s.node.status, isActive: s.node.isActive, startedAt: s.node.startedAt, endedAt: s.node.endedAt, row: s.node.row }, opts.now)
      out = own
    }
    if (s.node.startedAt !== undefined) out.duration = span(s.node.startedAt, s.node.endedAt, opts.now)
    rolled.set(s, out)
    return out
  }

  const out: Arc[] = []
  const place = (s: Struct, from: number, to: number, parent: string | undefined) => {
    const r = roll(s)
    const key = s.node.key
    out.push({
      key,
      depth: s.node.depth,
      start: from,
      end: to,
      tone: stateTone(s.node.status, s.node.badge),
      status: s.node.status,
      label: clip(`${s.node.name} — ${wordOf(s.node.status, s.node.badge)}`),
      name: clip(s.node.name),
      code: clip(codes.get(key) ?? ''),
      glyph: stateGlyph(s.node.status, s.node.badge),
      kind: 'session',
      parent,
      badge: s.node.badge,
      ...(s.node.kind === 'agent' ? { agent: true } : {}),
      progress: { done: r.done, total: r.total },
      tokens: r.tokens,
      spend: r.spend,
      model: s.node.kind === 'agent' ? s.node.row?.model : s.node.kind === 'main' ? opts.main?.model : s.node.kind === 'session' ? s.node.spent?.model : undefined,
      duration: r.duration,
      selected: opts.selected === key,
      ...(s.node.kind === 'session' ? { isStarted: true as const } : {}),
    })
    const count = s.members.length + (s.hidden.length > 0 ? 1 : 0) + s.kids.length
    if (count === 0) return
    const share = (to - from) / count
    // Equal shares of the span; with sub-sessions drawn, in proportion to the outermost arcs under each child, so every one of them has the same angle (ADR-0076).
    const weights = [...s.members.map(() => 1), ...(s.hidden.length > 0 ? [1] : []), ...s.kids.map(leavesOf)]
    const whole = weights.reduce((sum, w) => sum + w, 0)
    const edge = (index: number) => (hasStarted ? from + ((to - from) * weights.slice(0, index).reduce((sum, w) => sum + w, 0)) / whole : from + index * share)
    let at = 0
    for (const member of s.members) {
      const m = memberRoll(member, opts.now)
      out.push({
        key: member.key,
        depth: s.node.depth + 1,
        start: edge(at),
        end: edge(at + 1),
        tone: stateTone(member.status, member.badge),
        status: member.status,
        label: clip(`${member.label} — ${wordOf(member.status, member.badge)}`),
        name: clip(member.label),
        code: clip(codes.get(member.key) ?? ''),
        glyph: stateGlyph(member.status, member.badge),
        kind: 'member',
        parent: key,
        badge: member.badge,
        ...(member.background !== undefined ? { background: true as const } : {}),
        progress: { done: m.done, total: m.total },
        tokens: m.tokens,
        spend: m.spend,
        model: member.row?.model,
        duration: m.duration,
        selected: opts.selected === member.key,
      })
      at++
    }
    if (s.hidden.length > 0) {
      const h = sum(s.hidden.map(m => memberRoll(m, opts.now)))
      const status = s.moreFailed > 0 ? 'failed' : s.moreRunning > 0 ? 'running' : 'completed'
      const moreKey = `${key}+more`
      out.push({ key: moreKey, depth: s.node.depth + 1, start: edge(at), end: edge(at + 1), tone: stateTone(status), status, label: `+${s.hidden.length} more`, name: `+${s.hidden.length} MORE`, code: `+${s.hidden.length}`, glyph: stateGlyph(status), kind: 'member', parent: key, progress: { done: h.done, total: h.total }, tokens: h.tokens, spend: h.spend, duration: h.duration, selected: opts.selected === moreKey, hidden: { count: s.hidden.length, running: s.moreRunning, failed: s.moreFailed, background: s.moreBackground, backgroundRunning: s.moreBackgroundRunning } })
      at++
    }
    for (const kid of s.kids) {
      place(kid, edge(at), edge(at + 1), key)
      at++
    }
  }
  place(root, 0, 1, undefined)

  return out
}

/**
 * The steps the pane's centre counts for this session: its own task list plus
 * what sits below it, background commands included. The band reads the same
 * figure, so the two never tell different stories (S011.T029).
 */
export const sessionSteps = (input: SessionInput, now?: number, family: readonly FamilyMember[] = []) => {
  const centre = arcs(familyTree(input, family), { now })[0]
  return centre === undefined ? { done: 0, total: 0 } : { done: centre.progress.done, total: centre.progress.total }
}

/** An arc's roll-up and place for the KPI row and the selected-element panel: steps, tokens, time, direct children (a "+N" counts N), state, label, name, code, glyph, tone and its path of names from the centre. */
export const rollupOf = (list: readonly Arc[], key: string) => {
  const arc = list.find(a => a.key === key)
  if (arc === undefined) return undefined
  const path: string[] = []
  for (let at: Arc | undefined = arc; at !== undefined; at = at.parent === undefined ? undefined : list.find(a => a.key === at!.parent)) path.unshift(at.name)
  const children = list.reduce((n, a) => n + (a.parent !== key ? 0 : a.hidden ? a.hidden.count : 1), 0)
  return { done: arc.progress.done, total: arc.progress.total, tokens: arc.tokens, spend: arc.spend, model: arc.model, duration: arc.duration, children, status: arc.status, label: arc.label, name: arc.name, code: arc.code, glyph: arc.glyph, tone: arc.tone, path: path.join(' / ') }
}

/**
 * What an arc holds that is its own: its roll-up less the sessions it started
 * through the app (ADR-0076), each of which is a slice of its own. The KPI row
 * names this share beside the family's total.
 */
export const ownRollOf = (list: readonly Arc[], key: string) => {
  const arc = list.find(a => a.key === key)
  if (arc === undefined) return undefined
  const started = list.filter(a => a.parent === key && a.isStarted === true)
  const less = (pick: (a: Arc) => number) => started.reduce((sum, a) => sum + pick(a), 0)
  return {
    tokens: Math.max(0, arc.tokens - less(a => a.tokens)),
    spend: {
      usd: Math.max(0, arc.spend.usd - less(a => a.spend.usd)),
      priced: Math.max(0, arc.spend.priced - less(a => a.spend.priced)),
      unpriced: Math.max(0, arc.spend.unpriced - less(a => a.spend.unpriced)),
    },
  }
}

const TAU = Math.PI * 2
/** The most an SVG source may be. */
const SVG_MAX = 131072
const esc = (text: string) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
const n = (value: number) => (Math.round(value * 100) / 100).toString()

const rings = (list: readonly Arc[]) => Math.max(0, ...list.map(arc => arc.depth))

/** The share of the chart's radius the centre disc keeps: past three rings it gives up some, so the outer rings of a family of sessions stay readable (ADR-0076). */
const coreShare = (count: number, hasStarted: boolean) => (count <= 3 || !hasStarted ? 0.38 : Math.max(0.22, 0.38 - 0.04 * (count - 3)))
/** The fewest dots of radius a ring is drawn in on a terminal; rings past what the chart has dots for are left out, and the table lists their members. */
const RING_DOTS_MIN = 2

/** The agents the arcs stand for, a capped session's "+N" arc counting its hidden members and not itself; a background task is no agent. */
export const chartAgents = (list: readonly Arc[]) =>
  list.reduce((sum, arc) => sum + (arc.kind !== 'member' ? (arc.agent ? 1 : 0) : arc.hidden ? arc.hidden.count - arc.hidden.background : arc.background ? 0 : 1), 0)
/** How many of them run now, hidden ones included. */
export const chartRunning = (list: readonly Arc[]) =>
  list.reduce((sum, arc) => sum + (arc.kind !== 'member' ? 0 : arc.hidden ? arc.hidden.running - arc.hidden.backgroundRunning : !arc.background && arc.status === 'running' ? 1 : 0), 0)
/** The background tasks the arcs stand for, and how many of them run, hidden ones included (ADR-0049). */
export const chartBackground = (list: readonly Arc[]) =>
  list.reduce(
    (sum, arc) =>
      arc.kind !== 'member'
        ? sum
        : arc.hidden
          ? { total: sum.total + arc.hidden.background, running: sum.running + arc.hidden.backgroundRunning }
          : arc.background
            ? { total: sum.total + 1, running: sum.running + (arc.status === 'running' ? 1 : 0) }
            : sum,
    { total: 0, running: 0 },
  )

/** How many of them failed, hidden ones included. */
export const chartFailed = (list: readonly Arc[]) => list.reduce((sum, arc) => sum + (arc.kind !== 'member' ? ((arc.agent || arc.isStarted) && stateKind(arc.status, arc.badge) === 'failed' ? 1 : 0) : arc.hidden ? arc.hidden.failed : stateKind(arc.status, arc.badge) === 'failed' ? 1 : 0), 0)

/** The fill opacity of a sector by shape. A label is full-strength `currentColor`, so no fill is darker than a third of it: readable on a light page and a dark one without knowing which. */
const FILL = { run: SVG_OPACITY.faint, done: SVG_OPACITY.faint / 2, stop: SVG_OPACITY.faint / 4, centre: SVG_OPACITY.faint / 4 } as const

/**
 * How an arc is drawn, without a hue (an `Svg` has only `currentColor`, and a Raster is drawn in the terminal's
 * default): running solid, waiting (queued) hollow, failed hatched, blocked dotted, done solid and lighter, stopped
 * and idle fainter still. The centre disc is its own.
 */
type Shape = 'centre' | 'run' | 'wait' | 'fail' | 'block' | 'done' | 'stop'
const shapeOf = (arc: Arc): Shape => {
  if (arc.depth === 0) return 'centre'
  switch (stateKind(arc.status, arc.badge)) {
    case 'running': return 'run'
    case 'queued': return 'wait'
    case 'failed': return 'fail'
    case 'blocked': return 'block'
    case 'done': return 'done'
    default: return 'stop'
  }
}

const isSelected = (arc: Arc, opts: Opts) => arc.selected === true || opts.selected === arc.key

/** An annular sector's path; a full turn is two halves, a ring with a hole. */
const sector = (cx: number, cy: number, inner: number, outer: number, start: number, end: number) => {
  const point = (radius: number, turn: number) => `${n(cx + radius * Math.cos(turn * TAU - Math.PI / 2))} ${n(cy + radius * Math.sin(turn * TAU - Math.PI / 2))}`
  const circle = (radius: number) => `M${n(cx + radius)} ${n(cy)}A${n(radius)} ${n(radius)} 0 1 1 ${n(cx - radius)} ${n(cy)}A${n(radius)} ${n(radius)} 0 1 1 ${n(cx + radius)} ${n(cy)}Z`
  if (end - start >= 0.9999) return inner > 0 ? `${circle(outer)}${circle(inner)}` : circle(outer)
  const large = end - start > 0.5 ? 1 : 0
  const head = `M${point(outer, start)}A${n(outer)} ${n(outer)} 0 ${large} 1 ${point(outer, end)}`
  return inner > 0 ? `${head}L${point(inner, end)}A${n(inner)} ${n(inner)} 0 ${large} 0 ${point(inner, start)}Z` : `${head}L${n(cx)} ${n(cy)}Z`
}

/** An open arc line at one radius, for a track or a progress arc; a full turn is two halves. */
const line = (cx: number, cy: number, radius: number, start: number, end: number) => {
  const point = (turn: number) => `${n(cx + radius * Math.cos(turn * TAU - Math.PI / 2))} ${n(cy + radius * Math.sin(turn * TAU - Math.PI / 2))}`
  if (end - start >= 0.9999) return `M${n(cx + radius)} ${n(cy)}A${n(radius)} ${n(radius)} 0 1 1 ${n(cx - radius)} ${n(cy)}A${n(radius)} ${n(radius)} 0 1 1 ${n(cx + radius)} ${n(cy)}`
  return `M${point(start)}A${n(radius)} ${n(radius)} 0 ${end - start > 0.5 ? 1 : 0} 1 ${point(end)}`
}

/** The text that fits `room` pixels at `charWidth` each, cut with an ellipsis; none when fewer than three characters fit. */
const fit = (text: string, room: number, charWidth: number) => {
  const chars = Array.from(text)
  const fits = Math.floor(room / charWidth)
  return fits < 3 ? '' : chars.length <= fits ? text : `${chars.slice(0, fits - 1).join('')}…`
}

const MONO = 'ui-monospace,SFMono-Regular,Menlo,Consolas,monospace'
/** Text in `currentColor` at an opacity step. */
const text = (x: number, y: number, size: number, opacity: number, body: string, extra = '') =>
  `<text x="${n(x)}" y="${n(y)}" text-anchor="middle" dominant-baseline="central" font-family="${MONO}" font-size="${n(size)}" fill="currentColor" fill-opacity="${n(opacity)}"${extra}>${body}</text>`

/** The ids of the two patterns, referenced only by a local `#fragment`. */
const HATCH = 'aw-hatch'
const DOTS = 'aw-dots'

/**
 * Where the chart's rings lie at `size` pixels: the centre disc's radius, a
 * ring's width, and each arc's annular sector (radii and the turns it spans,
 * the gap between slices cut from its angle). One place for the drawing and for
 * a test that checks no text crosses its sector.
 */
export const chartGeometry = (list: readonly Arc[], size: number) => {
  const half = size / 2
  // Every length below scales with the chart (300 is the size the numbers were tuned at); a font keeps a floor in real pixels.
  const k = size / 300
  const count = rings(list)
  const hasStarted = list.some(arc => arc.isStarted === true)
  const outer = half - 2 * k - (count === 0 ? 0 : 12 * k)
  const core = count === 0 ? outer * 0.6 : outer * coreShare(count, hasStarted)
  const width = count === 0 ? 0 : (outer - core) / count
  const room = Math.max(5 * k, Math.min(12 * k, width * 0.3))
  const gap = 1.5 * k
  const of = (arc: Arc) => {
    const inner = arc.depth === 0 ? 0 : core + (arc.depth - 1) * width + (arc.depth === 1 ? 3 * k : 0)
    const out = arc.depth === 0 ? core : core + arc.depth * width - room
    // The gap between slices is cut from the angle.
    const pad = arc.depth === 0 || arc.end - arc.start >= 0.9999 ? 0 : Math.min((gap / 2 / Math.max(1, (inner + out) / 2)) / TAU, (arc.end - arc.start) / 4)
    return { inner, out, from: arc.start + pad, to: arc.end - pad }
  }
  return { half, k, count, hasStarted, outer, core, width, room, gap, of }
}

/** A text block's width in pixels: this module's own measure of a monospace character, 0.64 of the font size. */
export const TEXT_ADVANCE = 0.64

/** Whether the rectangle `w` by `h` centred at (cx, cy) lies inside an annular sector of a chart centred at (half, half): its outline sampled, edge by edge. */
export const rectInSector = (half: number, sector: { inner: number; out: number; from: number; to: number }, cx: number, cy: number, w: number, h: number): boolean => {
  const steps = 8
  for (let i = 0; i <= steps; i++) {
    const x = cx - w / 2 + (w * i) / steps
    const y = cy - h / 2 + (h * i) / steps
    for (const [px, py] of [[x, cy - h / 2], [x, cy + h / 2], [cx - w / 2, y], [cx + w / 2, y]] as const) {
      const dx = px - half
      const dy = py - half
      const r = Math.hypot(dx, dy)
      const turn = (((Math.atan2(dx, -dy) / TAU) % 1) + 1) % 1
      if (r < sector.inner || r > sector.out || turn < sector.from || (turn > sector.to && !(sector.to >= 0.9999))) return false
    }
  }
  return true
}

/** The largest font, from `most` down to 7px in half-pixel steps, at which a block of `chars` characters and `lines` lines of height (in font sizes) sits inside the sector with a pixel to spare; none when even 7px does not fit. */
const fitFont = (half: number, sector: { inner: number; out: number; from: number; to: number }, cx: number, cy: number, chars: number, lines: number, most: number): number | undefined => {
  for (let font = Math.max(7, most); font >= 7; font -= 0.5) {
    if (rectInSector(half, sector, cx, cy, chars * font * TEXT_ADVANCE + 2, lines * font + 2)) return font
  }
  return undefined
}

/**
 * The sunburst as an `<svg>`, monochrome: an `Svg` reaches only `currentColor`, the surface's text colour, so
 * every mark is that colour at an opacity step (`SVG_OPACITY`) and the state shows by shape, never by hue (the
 * table beside it keeps the state colours, through theme keys): running a solid fill, waiting hollow (an outline
 * only), failed hatched (diagonal lines), blocked dotted, done a lighter solid, stopped and idle lighter still. The
 * selected arc has a full-strength outline, the widest stroke. The centre disc says this session's state, steps and
 * time; each ring sector has a progress arc on a track just outside it, its code and steps inside when they fit,
 * and a glyph outside a failed, blocked or running one (the running one pulses); a `<title>` each.
 *
 * Labels sit on the fill in full-strength `currentColor`; the fills are kept light (`FILL`) so they stay readable
 * on either page, which is the simplest option that needs no knowledge of the page colour. The glyphs have no halo.
 */
export const sunburstSvg = (list: readonly Arc[], size: number, opts: Opts = {}): string => {
  const { half, k, hasStarted, core, room, of } = chartGeometry(list, size)
  const fontPx = Math.max(7, 7.5 * k)
  const charW = fontPx * 0.64
  const glyphPx = Math.max(7, 8 * k)
  const tile = Math.max(3.5, 4 * k)
  const defs =
    `<defs>` +
    `<pattern id="${HATCH}" patternUnits="userSpaceOnUse" width="${n(tile)}" height="${n(tile)}" patternTransform="rotate(45)"><line x1="0" y1="0" x2="0" y2="${n(tile)}" stroke="currentColor" stroke-opacity="${SVG_OPACITY.label}" stroke-width="${n(Math.max(1, 1.2 * k))}"/></pattern>` +
    `<pattern id="${DOTS}" patternUnits="userSpaceOnUse" width="${n(tile)}" height="${n(tile)}"><circle cx="${n(tile / 2)}" cy="${n(tile / 2)}" r="${n(Math.max(0.7, 0.9 * k))}" fill="currentColor" fill-opacity="${SVG_OPACITY.body}"/></pattern>` +
    `</defs>`
  const draw = (rich: boolean) => {
    const parts: string[] = []
    const extras: string[] = []
    for (const arc of list) {
      const shape = shapeOf(arc)
      const kind = stateKind(arc.status, arc.badge)
      const chosen = isSelected(arc, opts)
      // The outline each shape keeps, so a pattern or a faint fill still has an edge; the selection is the widest and the strongest.
      const edge = Math.max(1, 1.5 * k)
      const stroke = chosen
        ? ` stroke="currentColor" stroke-opacity="${SVG_OPACITY.primary}" stroke-width="${n(Math.max(2.5, 3 * k))}"`
        : shape === 'wait' ? ` stroke="currentColor" stroke-opacity="${SVG_OPACITY.body}" stroke-width="${n(edge)}"`
        : shape === 'fail' || shape === 'block' ? ` stroke="currentColor" stroke-opacity="${SVG_OPACITY.body}" stroke-width="${n(Math.max(1, k))}"`
        : shape === 'centre' ? ` stroke="currentColor" stroke-opacity="${SVG_OPACITY.body}" stroke-width="${n(edge)}"`
        : ''
      const title = `<title>${esc(`${arc.code === '' || arc.name.startsWith(`${arc.code} ·`) ? '' : `${arc.code} · `}${arc.name.toUpperCase()} — ${wordOf(arc.status, arc.badge)} · ${arc.progress.done}/${arc.progress.total} STEPS · ${hms(arc.duration)} · ${tokensText(arc.tokens)} TOK`)}</title>`
      const { inner, out, from, to } = of(arc)
      const fill =
        shape === 'wait' ? ' fill="none"'
        : shape === 'fail' ? ` fill="url(#${HATCH})"`
        : shape === 'block' ? ` fill="url(#${DOTS})"`
        : ` fill="currentColor" fill-opacity="${FILL[shape]}"`
      parts.push(`<path d="${sector(half, half, inner, out, from, to)}"${fill}${stroke} fill-rule="evenodd">${rich ? title : ''}</path>`)
      if (arc.depth === 0) continue

      // The track and the progress arc, just outside the sector.
      const track = out + 2.5 * k
      extras.push(`<path d="${line(half, half, track, from, to)}" fill="none" stroke="currentColor" stroke-opacity="${SVG_OPACITY.faint}" stroke-width="${n(3 * k)}"/>`)
      const fraction = arc.progress.total > 0 ? Math.min(1, arc.progress.done / arc.progress.total) : 0
      if (fraction > 0) extras.push(`<path d="${line(half, half, track, from, from + (to - from) * fraction)}" fill="none" stroke="currentColor" stroke-opacity="${SVG_OPACITY.primary}" stroke-width="${n(3 * k)}"/>`)
      if (!rich) continue

      // The code and steps inside, when the sector has room at its middle.
      const mid = (arc.start + arc.end) / 2
      const phi = mid * TAU
      const radius = (inner + out) / 2
      const thick = out - inner
      const arcLen = (arc.end - arc.start) * TAU * radius
      const across = Math.abs(Math.cos(phi)) * arcLen + Math.abs(Math.sin(phi)) * thick
      const high = Math.abs(Math.sin(phi)) * arcLen + Math.abs(Math.cos(phi)) * thick
      if (hasStarted) {
        // With sessions below, the rings are thin: the font shrinks to fit the sector (never under 7px), code and steps if both fit, the code alone if not, else no label.
        const steps = `${arc.progress.done}/${arc.progress.total}`
        const cx = half + radius * Math.sin(phi)
        const cy = half - radius * Math.cos(phi)
        const sector = { inner, out, from, to }
        const two = arc.code === '' ? undefined : fitFont(half, sector, cx, cy, Math.max(arc.code.length, steps.length), 2.2, fontPx)
        const one = two === undefined && arc.code !== '' ? fitFont(half, sector, cx, cy, arc.code.length, 1, fontPx) : undefined
        if (two !== undefined) extras.push(text(cx, cy - two * 0.6, two, SVG_OPACITY.primary, esc(arc.code)) + text(cx, cy + two * 0.6, two, SVG_OPACITY.body, steps))
        else if (one !== undefined) extras.push(text(cx, cy, one, SVG_OPACITY.primary, esc(arc.code)))
      } else if (high >= 20 * k && across >= 22 * k) {
        const label = arc.code === '' ? fit(arc.name.toUpperCase(), across - 6 * k, charW) : arc.code.length * charW <= across - 6 * k ? arc.code : ''
        if (label !== '') {
          const cx = half + radius * Math.sin(phi)
          const cy = half - radius * Math.cos(phi)
          const steps = `${arc.progress.done}/${arc.progress.total}`
          extras.push(text(cx, cy - fontPx * 0.6, fontPx, SVG_OPACITY.primary, esc(label)) + text(cx, cy + fontPx * 0.6, fontPx, SVG_OPACITY.body, steps))
        }
      }
      // A failed or blocked sector gets a static glyph outside it; a running one a ● that pulses, the only motion there is.
      if (kind === 'failed' || kind === 'blocked' || kind === 'running') {
        const glyphAt = out + room * 0.75
        const pulse = kind === 'running' ? '<animate attributeName="opacity" values="1;0.35;1" dur="1.5s" repeatCount="indefinite"/>' : ''
        extras.push(`<text x="${n(half + glyphAt * Math.sin(phi))}" y="${n(half - glyphAt * Math.cos(phi))}" text-anchor="middle" dominant-baseline="central" font-family="${MONO}" font-size="${n(glyphPx)}" fill="currentColor" fill-opacity="${SVG_OPACITY.primary}">${arc.glyph}${pulse}</text>`)
      }
    }

    // The centre: this session's state, steps and time.
    const centre = list.find(arc => arc.depth === 0)
    if (centre !== undefined) {
      // Never smaller than 7px (the count 9px); under 40px of core the THIS SESSION line goes.
      const fs = core * 0.15
      const small = Math.max(7, fs * 1.1)
      const steps = `${centre.progress.done}/${centre.progress.total}`
      const titled = core >= 40
      const lines = [
        titled ? text(half, half - core * 0.42, Math.max(7, fs * 0.85), SVG_OPACITY.label, 'THIS SESSION', ' letter-spacing="1"') : '',
        text(half, half - core * (titled ? 0.14 : 0.36), small, SVG_OPACITY.primary, `${centre.glyph} ${esc(wordOf(centre.status, centre.badge))}`),
        text(half, half + core * (titled ? 0.17 : 0.02), Math.max(9, fs * 1.8), SVG_OPACITY.primary, `${steps}<tspan font-size="${n(Math.max(7, fs * 0.85))}" fill-opacity="${SVG_OPACITY.label}"> STEPS</tspan>`),
        text(half, half + core * (titled ? 0.46 : 0.4), small, SVG_OPACITY.body, hms(centre.duration)),
      ]
      extras.push(...lines)
    }

    const isPatterned = list.some(arc => ['fail', 'block'].includes(shapeOf(arc)))
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${n(size)} ${n(size)}" width="${n(size)}" height="${n(size)}">${isPatterned ? defs : ''}${parts.join('')}${extras.join('')}</svg>`
  }
  const full = draw(true)
  if (full.length <= SVG_MAX) return full
  const bare = draw(false)
  if (bare.length <= SVG_MAX) return bare

  // Still too long: a summary, the centre disc and the running count.
  const summary = `<circle cx="${n(half)}" cy="${n(half)}" r="${n(core)}" fill="currentColor" fill-opacity="${FILL.run}"/><text x="${n(half)}" y="${n(half)}" text-anchor="middle" dominant-baseline="central" font-family="sans-serif" font-size="${n(core * 0.9)}" fill="currentColor">${chartRunning(list)}</text>`

  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${n(size)} ${n(size)}" width="${n(size)}" height="${n(size)}">${summary}</svg>`
}

const BRAILLE = [
  [0x01, 0x02, 0x04, 0x40],
  [0x08, 0x10, 0x20, 0x80],
] as const

/** A Raster cell colour of the terminal's default (bit 24 alone). */
const DEFAULT = 0x01000000

/** Whether the dot at grid (x, y) is in a shape's pattern: running every dot, done a checker, failed diagonal lines, blocked a lattice of dots, stopped one dot a cell. */
const isDotOf = (shape: Shape, x: number, y: number) =>
  shape === 'done' ? (x + y) % 2 === 0
  : shape === 'fail' ? (x + y) % 3 === 0
  : shape === 'block' ? x % 2 === 0 && y % 2 === 0
  : shape === 'stop' ? x % 2 === 0 && y % 4 === 0
  : true

/**
 * The sunburst as a `Raster`'s `cells`: `columns * rows` little-endian u32
 * triplets `[code point, foreground, background]`, in braille (2×4 dots a
 * cell; a cell is about twice as tall as wide, so a dot is square and the
 * chart round). A Raster's colour is a number (`0x00RRGGBB`) or the terminal's
 * default, and the mod reads no number off the theme (ADR-0071), so every cell
 * is drawn in the default and the state shows by the dots: each ring sector
 * keeps a dot row outside it for its progress, set only over the done
 * fraction; running is every dot, done a checker, failed diagonal lines,
 * blocked a lattice, stopped a dot a cell, a waiting arc its boundary only;
 * the selected one at full density; an empty cell is a space.
 */
export const sunburstCells = (list: readonly Arc[], columns: number, rows: number, opts: Opts = {}): string => {
  const wide = columns * 2
  const tall = rows * 4
  const radius = Math.min(wide, tall) / 2
  const all = rings(list)
  // Only a chart that draws sessions started through the app gives up centre radius past three rings, and only its rings with dots are drawn; any other is as 0.15.1 drew it (ADR-0076).
  const hasStarted = list.some(arc => arc.isStarted === true)
  const core = all === 0 ? radius * 0.6 : radius * (all <= 3 || !hasStarted ? 0.3 : Math.max(0.18, 0.3 - 0.03 * (all - 3)))
  const count = all === 0 ? 0 : hasStarted ? Math.max(1, Math.min(all, Math.floor((radius - core) / RING_DOTS_MIN))) : all
  const step = count === 0 ? 1 : (radius - core) / count
  // A dot row for progress outside each sector, when a ring is wide enough to spare it.
  const band = step >= 3 ? 1.2 : 0
  const byRing: Arc[][] = Array.from({ length: count + 1 }, () => [])
  list.forEach(arc => arc.depth <= count && byRing[arc.depth]?.push(arc))

  // The arc a point of the dot grid lies in (its body, or its progress row), or undefined outside the chart.
  const at = (x: number, y: number): { arc: Arc; band: boolean } | undefined => {
    const dx = x - wide / 2
    const dy = y - tall / 2
    const r = Math.hypot(dx, dy)
    if (r >= radius || (count === 0 && r >= core)) return undefined
    const ring = r < core ? 0 : Math.min(count, 1 + Math.floor((r - core) / step))
    const turn = (((Math.atan2(dy, dx) + Math.PI / 2) / TAU) % 1 + 1) % 1
    const arc = byRing[ring]?.find(a => turn >= a.start && (turn < a.end || a.end >= 1))
    if (arc === undefined) return undefined
    if (ring === 0 || band === 0 || r - core - (ring - 1) * step < step - band) return { arc, band: false }
    const fraction = arc.progress.total > 0 ? Math.min(1, arc.progress.done / arc.progress.total) : 0

    return turn < arc.start + (arc.end - arc.start) * fraction ? { arc, band: true } : undefined
  }

  const words = new Uint32Array(columns * rows * 3)
  for (let row = 0; row < rows; row++) {
    for (let column = 0; column < columns; column++) {
      let bits = 0
      for (let i = 0; i < 2; i++) {
        for (let j = 0; j < 4; j++) {
          const gx = column * 2 + i
          const gy = row * 4 + j
          const hit = at(gx + 0.5, gy + 0.5)
          if (hit === undefined) continue
          const arc = hit.arc
          if (!hit.band && !isSelected(arc, opts)) {
            const shape = shapeOf(arc)
            // A waiting arc is outlined: a dot with the same arc on all four sides is inside it.
            if (shape === 'wait' && [[1, 0], [-1, 0], [0, 1], [0, -1]].every(([a, b]) => { const o = at(gx + 0.5 + a!, gy + 0.5 + b!); return o !== undefined && o.arc === arc && !o.band })) continue
            if (!isDotOf(shape, gx, gy)) continue
          }
          bits |= BRAILLE[i]![j]!
        }
      }
      const cell = (row * columns + column) * 3
      words[cell] = bits === 0 ? 0x20 : 0x2800 + bits
      words[cell + 1] = DEFAULT
      words[cell + 2] = DEFAULT
    }
  }

  // Little-endian whatever the host's order, then standard padded base64.
  const bytes = new Uint8Array(words.length * 4)
  const view = new DataView(bytes.buffer)
  words.forEach((word, index) => view.setUint32(index * 4, word, true))
  let binary = ''
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000))

  return btoa(binary)
}

import { expect, test } from 'claude-code/testing'

import { CAPPED, DELEGATING, LEAD, OWNER, ROOT, keptOf, listText } from '../preview/fixtures'
import type { Started } from '../preview/fixtures'
import type { FamilyMember } from '../types'
import { descendantsOf, drawnLedger, familyRows, familyRunning, familyTree, inputOf, joinRows, parseSessions, runningSubSessions, stateOf } from './family'
import type { ListedSession } from './family'
import { typeStats } from './stats'
import type { SessionInput } from './sessions'
import { sessionTree } from './sessions'
import { arcs, chartAgents, chartFailed, chartGeometry, chartRunning, ownRollOf, sessionSteps, sunburstSvg } from './sunburst'
import type { Arc } from './sunburst'

// A family as follow.ts builds it: the app's list, narrowed to a host's descendants, joined to the rows the store holds.
const kept = (specs: readonly Started[]) => specs.map(one => keptOf(one))
const familyOf = (host: string, specs: readonly Started[] = OWNER): FamilyMember[] => joinRows(descendantsOf(host, parseSessions(listText(specs)) ?? []), kept(specs))
/** What a session's own pane is drawn from: its own kept rows. */
const inputFor = (host: string): { input: SessionInput; main: ReturnType<typeof keptOf>['main'] } => {
  const own = keptOf(OWNER.find(one => one.host === host)!)
  return { input: { rows: own.agents, runs: [], tones: {}, tasks: own.tasks as never, ledger: [] }, main: own.main }
}
const rootInput = (): SessionInput => ({ rows: [], runs: [], tones: {}, tasks: [], ledger: [] })

/** The sum of what the specs spent and their agents hold, worked out here from the fixture alone. */
const sumOf = (hosts: readonly string[]) => {
  const own = OWNER.filter(one => hosts.includes(one.host))
  return {
    usd: own.reduce((sum, one) => sum + one.usd + one.agents.reduce((s, a) => s + a.usd, 0), 0),
    tokens: own.reduce((sum, one) => sum + one.agents.reduce((s, a) => s + a.tokens, 0), 0),
    agents: own.reduce((sum, one) => sum + one.agents.length, 0),
  }
}
const near = (a: number, b: number) => expect(Math.abs(a - b) < 1e-9, `${a} vs ${b}`).toBe(true)

const ALL = OWNER.map(one => one.host)
const BELOW_BUILD = ['local_build', 'local_parser', 'local_lexer', 'local_tests']

test('list_sessions text: a JSON array, the sentence for none, and anything else is no answer, never a throw', () => {
  const rows = parseSessions(JSON.stringify([{ sessionId: 'local_a', title: 'A', state: 'working', isRunning: true, live: true, isArchived: false, startedBy: 'local_r', lastActivityAt: '2026-12-16T10:00:00.000Z' }, { sessionId: 'local_b' }]))
  expect(rows).toEqual([
    { id: 'local_a', title: 'A', startedBy: 'local_r', state: 'working', isRunning: true, isLive: true, isArchived: false, lastActivityAt: Date.parse('2026-12-16T10:00:00.000Z') },
    { id: 'local_b', title: '', startedBy: undefined, state: undefined, isRunning: false, isLive: false, isArchived: false, lastActivityAt: undefined },
  ])
  expect(parseSessions('No other sessions found.')).toEqual([])
  expect(parseSessions('[]')).toEqual([])
  for (const bad of ['', 'nope', '{"sessionId":"x"}', '[1, null, "x", {"title":"no id"}, {"sessionId":""}]', undefined, 7, null]) {
    const out = parseSessions(bad as never)
    expect(out === undefined || out.length === 0, String(bad)).toBe(true)
  }
  expect(parseSessions('{"truncated":')).toBeUndefined()
})

test("descendants: what a session started and what those started, never its parent, its siblings or itself; a cycle ends", () => {
  const listed = parseSessions(
    listText([
      { host: 'local_parent', by: 'local_grand', title: 'P', usd: 0, agents: [] },
      { host: 'local_sibling', by: 'local_parent', title: 'S', usd: 0, agents: [] },
      { host: 'local_me', by: 'local_parent', title: 'Me', usd: 0, agents: [] },
      { host: 'local_kid', by: 'local_me', title: 'K', usd: 0, agents: [] },
      { host: 'local_grandkid', by: 'local_kid', title: 'G', usd: 0, agents: [] },
      { host: 'local_stranger', by: 'local_other', title: 'X', usd: 0, agents: [] },
    ]),
  )!
  expect(descendantsOf('local_me', listed).map(one => one.id)).toEqual(['local_kid', 'local_grandkid'])
  expect(descendantsOf('local_nobody', listed)).toEqual([])
  // A loop of sessions that started one another: each is drawn once, and the host's own start is not one of its sub-sessions.
  const loop = parseSessions(
    listText([
      { host: 'local_a', by: 'local_b', title: 'A', usd: 0, agents: [] },
      { host: 'local_b', by: 'local_a', title: 'B', usd: 0, agents: [] },
      { host: 'local_c', by: 'local_c', title: 'C', usd: 0, agents: [] },
    ]),
  )!
  expect(descendantsOf('local_a', loop)).toEqual([])
  expect(descendantsOf('local_c', loop)).toEqual([])
  const deep = parseSessions(listText([{ host: 'local_a', by: 'local_r', title: 'A', usd: 0, agents: [] }, { host: 'local_b', by: 'local_a', title: 'B', usd: 0, agents: [] }, { host: 'local_c', by: 'local_b', title: 'C', usd: 0, agents: [] }, { host: 'local_a2', by: 'local_c', title: 'again', usd: 0, agents: [] }]))!
  expect(descendantsOf('local_r', deep).map(one => one.id)).toEqual(['local_a', 'local_b', 'local_c', 'local_a2'])
})

test('rows join by the app id: the newest of several engine ids wins (after /clear), none draws the session by name with no figures', () => {
  const listed: ListedSession[] = [
    { id: 'local_a', title: 'A', startedBy: ROOT, isRunning: false, isLive: true, isArchived: false },
    { id: 'local_b', title: 'B', startedBy: ROOT, isRunning: false, isLive: true, isArchived: false },
  ]
  const older = { ...keptOf(OWNER[0]!, 100), hostId: 'local_a', sessionId: 'eng-old' }
  const newer = { ...keptOf(OWNER[1]!, 500), hostId: 'local_a', sessionId: 'eng-new' }
  const [a, b] = joinRows(listed, [older, newer])
  expect(a?.rows?.sessionId).toBe('eng-new')
  expect(a?.rows).not.toHaveProperty('hostId')
  expect(b?.rows).toBeUndefined()
  expect(b?.title).toBe('B')
  // The same set in the other order picks the same one.
  expect(joinRows(listed, [newer, older])[0]?.rows?.sessionId).toBe('eng-new')
})

test("a sub-session's state: failed fails, archived is done, one not live is idle, then working runs, needs_input is the NEEDS YOU badge, otherwise idle", () => {
  const word = (state: string | undefined, isArchived = false, isLive = true) => stateOf({ state, isArchived, isLive })
  expect(word('working')).toMatchObject({ status: 'running', isActive: true })
  expect(word('needs_input')).toMatchObject({ status: 'idle', badge: { status: 'caution', word: 'NEEDS YOU' } })
  expect(word('failed')).toMatchObject({ status: 'failed', badge: { status: 'critical', word: 'FAILED' }, isActive: false })
  expect(word('failed', false, false)).toMatchObject({ status: 'failed', isActive: false })
  expect(word('idle', true)).toMatchObject({ status: 'completed', isActive: false })
  expect(word('unread')).toMatchObject({ status: 'idle' })
  expect(word(undefined)).toMatchObject({ status: 'idle' })
  // Closed and not archived: idle, whatever its last word was (a session that quit while working is not running).
  for (const state of ['working', 'needs_input', 'idle', undefined]) expect(word(state, false, false), String(state)).toEqual({ status: 'idle', isActive: true })
  expect(runningSubSessions(familyOf(ROOT))).toBe(2)
})

test("in a session that is not live, a row still marked running is drawn stopped, its ledger cancelled and its background task killed", () => {
  const member = (isLive: boolean): FamilyMember => ({
    id: 'local_x',
    startedBy: ROOT,
    title: 'X',
    isLive,
    isArchived: false,
    rows: {
      ...keptOf(OWNER[2]!),
      background: [{ id: 'b1', kind: 'shell', description: 'tail', status: 'running', startedAt: 5 }],
      ledger: [{ id: 'T1', role: 'builder', objective: 'o', deps: [], status: 'running', requested: { model: 'm', effort: 'e' }, createdAt: 1 }],
    },
  })
  expect(inputOf(member(false)).rows.map(row => row.status)).toEqual(['completed', 'killed'])
  expect(inputOf(member(false)).ledger.map(task => task.status)).toEqual(['cancelled'])
  expect(inputOf(member(false)).background?.map(task => task.status)).toEqual(['killed'])
  expect(inputOf(member(true)).rows.map(row => row.status)).toEqual(['completed', 'running'])
  expect(familyRunning([member(false)])).toBe(0)
  expect(familyRunning([member(true)])).toBe(2)
  // No rows at all: nothing to draw, nothing to count.
  expect(inputOf({ id: 'local_y', startedBy: ROOT, title: 'Y', isLive: true, isArchived: false })).toMatchObject({ rows: [], tasks: [], ledger: [] })
})

test("stopped rows end at the app's last activity, else when their rows were last written", () => {
  const member = (lastActivityAt?: number): FamilyMember => ({ id: 'local_x', startedBy: ROOT, title: 'X', isLive: false, isArchived: false, ...(lastActivityAt === undefined ? {} : { lastActivityAt }), rows: { ...keptOf(OWNER[2]!, 900), ledger: [{ id: 'T1', role: 'b', objective: 'o', deps: [], status: 'running', requested: { model: 'm', effort: 'e' }, createdAt: 1 }] } })
  expect(inputOf(member(5_000)).rows[1]).toMatchObject({ status: 'killed', endedAt: 5_000 })
  expect(inputOf(member(5_000)).ledger[0]).toMatchObject({ status: 'cancelled', endedAt: 5_000 })
  expect(inputOf(member()).rows[1]).toMatchObject({ status: 'killed', endedAt: 900 })
})

// The label text is monospace at 0.64 of its font size per character. Every text of a ring must lie inside the
// annular sector of the arc it names: checked here from the Svg's own numbers, not by the drawing's own test.
test('with sessions below, no label crosses its sector edge at 300, 490 and 700 px, a font never under 7 px, and the first ring names its sessions', () => {
  const list = arcs(familyTree(rootInput(), familyOf(ROOT)))
  const TAU = Math.PI * 2
  for (const size of [300, 490, 700]) {
    const svg = sunburstSvg(list, size)
    const geometry = chartGeometry(list, size)
    const sectors = list.filter(arc => arc.depth > 0).map(arc => ({ arc, ...geometry.of(arc) }))
    const labels = [...svg.matchAll(/<text x="([\d.-]+)" y="([\d.-]+)"[^>]*font-size="([\d.]+)"[^>]*>([^<]*)<\/text>/g)]
      .map(one => ({ x: Number(one[1]), y: Number(one[2]), font: Number(one[3]), body: one[4]! }))
      .filter(one => /^([A-Z]+\d+|\d+\/\d+)$/.test(one.body) && Math.hypot(one.x - size / 2, one.y - size / 2) > geometry.core)
    expect(labels.length, `labels at ${size}`).toBeGreaterThanOrEqual(size === 300 ? 6 : size === 490 ? 10 : 12)
    for (const one of labels) {
      expect(one.font, `${one.body} font at ${size}`).toBeGreaterThanOrEqual(7)
      const w = one.body.length * one.font * 0.64
      const h = one.font
      const at = { r: Math.hypot(one.x - size / 2, one.y - size / 2), turn: (Math.atan2(one.x - size / 2, size / 2 - one.y) / TAU + 1) % 1 }
      const owner = sectors.find(sector => at.r >= sector.inner && at.r <= sector.out && at.turn >= sector.from && at.turn <= sector.to)
      expect(owner, `${one.body} at ${size} sits in a sector`).toBeDefined()
      // The four corners and the middle of each edge of the text's box, each inside the sector's radii and angles.
      for (const [dx, dy] of [[-1, -1], [1, -1], [-1, 1], [1, 1], [0, -1], [0, 1], [-1, 0], [1, 0]] as const) {
        const px = one.x + (dx * w) / 2 - size / 2
        const py = one.y + (dy * h) / 2 - size / 2
        const r = Math.hypot(px, py)
        const turn = (Math.atan2(px, -py) / TAU + 1) % 1
        const where = `${one.body} (${dx},${dy}) at ${size}`
        expect(r, `${where} inner`).toBeGreaterThanOrEqual(owner!.inner - 1e-6)
        expect(r, `${where} outer`).toBeLessThanOrEqual(owner!.out + 1e-6)
        expect(turn, `${where} from`).toBeGreaterThanOrEqual(owner!.from - 1e-9)
        expect(turn, `${where} to`).toBeLessThanOrEqual(owner!.to + 1e-9)
      }
    }
    // Ring 1, wherever it lies (3 and 9 o'clock included, where the room test once wanted 22 px across): each session's code is there.
    const first = sectors.filter(sector => sector.arc.depth === 1 && sector.arc.isStarted)
    expect(first.length).toBeGreaterThan(0)
    if (size >= 490) for (const sector of first) expect(labels.some(one => one.body === sector.arc.code), `${sector.arc.code} labelled at ${size}`).toBe(true)
  }
})

test('sub-session arcs, rows and S codes keep their order whatever state each is in: by id, not by who is active', () => {
  const orderOf = (state: Record<string, string>) => {
    const specs = OWNER.map(one => ({ ...one, state: state[one.host] ?? one.state }))
    const tree = familyTree(rootInput(), familyOf(ROOT, specs))
    const list = arcs(tree)
    return { rows: tree.filter(node => node.kind === 'session').map(node => node.key), codes: list.filter(arc => arc.isStarted).map(arc => `${arc.key}=${arc.code}`).sort(), arcs: list.filter(arc => arc.isStarted).map(arc => `${arc.key}@${arc.start.toFixed(6)}`) }
  }
  const before = orderOf({})
  // The reviewer's session starts working and the builder's falls idle, the lexer fails and the docs one is unarchived: nothing moves.
  const after = orderOf({ local_review: 'working', local_build: 'idle', local_lexer: 'failed' })
  expect(after).toEqual(before)
  // Siblings are in id order: build before review, lexer before parser.
  expect(before.rows.indexOf('local_build')).toBeLessThan(before.rows.indexOf('local_review'))
  expect(before.rows.indexOf('local_lexer')).toBeLessThan(before.rows.indexOf('local_parser'))
})

test("a failed sub-session is a failed arc: the KPI's FAILED counts it, hidden members or not", () => {
  const specs = OWNER.map(one => (one.host === 'local_lexer' ? { ...one, state: 'failed' } : one))
  const list = arcs(familyTree(rootInput(), familyOf(ROOT, specs)))
  expect(chartFailed(list)).toBe(1)
  expect(chartFailed(arcs(familyTree(rootInput(), familyOf(ROOT))))).toBe(0)
  const two = arcs(familyTree(rootInput(), familyOf(ROOT, specs.map(one => (one.host === 'local_docs' ? { ...one, state: 'failed' } : one)))))
  expect(chartFailed(two)).toBe(2)
})

test("a session with the orchestrator's ledger and a Workflow run of its own: its totals hold every agent of both, and its tree has the ORCH and run nodes inside it", () => {
  const family = familyOf(ROOT, LEAD)
  const tree = familyTree(rootInput(), family)
  const keys = tree.map(node => node.key)
  expect(keys).toEqual(expect.arrayContaining(['local_lead', 'local_lead:orch', 'local_lead:run:wf_9']))
  expect(tree.find(node => node.key === 'local_lead:orch')!.depth).toBe(2)
  expect(tree.find(node => node.key === 'local_lead:run:wf_9')!.running.length + tree.find(node => node.key === 'local_lead:run:wf_9')!.completed.length).toBe(2)
  expect(tree.find(node => node.key === 'local_lead:orch')!.running.length + tree.find(node => node.key === 'local_lead:orch')!.completed.length).toBe(2)
  const list = arcs(tree)
  const lead = list.find(arc => arc.key === 'local_lead')!
  expect(lead.tokens).toBe(1_000)
  near(lead.spend.usd, 1 + 0.1 + 0.2 + 0.3 + 0.4)
  expect(chartAgents(list)).toBe(4)
  // The centre holds it all; the agents under the ORCH and the run are counted once each.
  expect(list[0]!.tokens).toBe(1_000)
  expect(familyRows(family).rows).toHaveLength(4)
  expect(familyRows(family).ledger).toHaveLength(2)
  // The leaves: each task and each workflow agent is an outermost arc beneath its node, every one the same angle.
  const leaves = list.filter(arc => !list.some(other => other.parent === arc.key))
  expect(leaves).toHaveLength(4)
  for (const leaf of leaves) near(leaf.end - leaf.start, 0.25)
})

test('a session with an agent that delegates and one with more agents than the chart draws: every outermost arc has one angle, and the totals hold', () => {
  const specs = [DELEGATING, CAPPED]
  const family = familyOf(ROOT, specs)
  const list = arcs(familyTree(rootInput(), family))
  const leaves = list.filter(arc => !list.some(other => other.parent === arc.key))
  const angle = leaves[0]!.end - leaves[0]!.start
  for (const leaf of leaves) near(leaf.end - leaf.start, angle)
  near(angle * leaves.length, 1)
  // The delegating agent holds two: they and its sibling are the session's three outermost arcs; the capped session's ring ends in a "+N" arc beside its drawn members.
  const deleg = list.filter(arc => arc.key.startsWith('local_deleg:'))
  expect(deleg.filter(arc => arc.depth === 3)).toHaveLength(2)
  expect(deleg.filter(arc => !list.some(other => other.parent === arc.key))).toHaveLength(3)
  const capped = list.filter(arc => arc.key.startsWith('local_capped:') || arc.key === 'local_capped+more')
  const more = list.filter(arc => arc.hidden !== undefined)
  expect(more.map(arc => arc.key)).toEqual(['local_capped+more'])
  expect(more[0]!.hidden!.count + capped.length - 1).toBe(170)
  expect(capped.length).toBeLessThan(170)
  expect(leaves.length).toBe(3 + capped.length)
  // Totals: every agent and every dollar, the hidden ones included.
  const deleg4 = list.find(arc => arc.key === 'local_deleg')!
  expect(deleg4.tokens).toBe(1_000)
  near(deleg4.spend.usd, 1 + 1)
  const cap = list.find(arc => arc.key === 'local_capped')!
  expect(cap.tokens).toBe(1_700)
  near(cap.spend.usd, 2 + 1.7)
  expect(list[0]!.tokens).toBe(2_700)
  expect(chartAgents(list)).toBe(174)
})

test("AGENT TYPES leaves out a task run as a drawn session, this session's and a sub-session's, as the ORCH node does: an agent keeps its own type, not the task's role", () => {
  const task = (agentId: string, sessionId: string) => ({ id: 'T9', role: 'worker', objective: 'o', deps: [], status: 'running' as const, requested: { model: 'm', effort: 'e' }, createdAt: 1, agentId, runAs: 'session' as const, sessionId })
  const lead = familyOf(ROOT, LEAD)[0]!
  const family: FamilyMember[] = [{ ...lead, rows: { ...lead.rows!, ledger: [task('local_lead-agent-1', 'local_helper')] } }, { id: 'local_helper', startedBy: 'local_lead', title: 'Helper', isLive: true, isArchived: false }]
  const types = (own: ReturnType<typeof task>[]) => typeStats([...own.map(one => ({ id: one.agentId, type: 'Explore', description: 'd', status: 'completed' as const, startedAt: 1, endedAt: 2, calls: 1, tokens: 1 })), ...familyRows(family).rows], [...drawnLedger(own, family), ...familyRows(family).ledger], 10).map(one => one.type)
  // Inside the sub-session: the task is left out, so the agent is an Explore, not a worker.
  expect(familyRows(family).ledger.map(one => one.id)).not.toContain('T9')
  expect(types([])).not.toContain('worker')
  // This session's own ledger: the task whose session is drawn is dropped, one whose session is not stays.
  expect(drawnLedger([task('a1', 'local_helper'), task('a2', 'local_gone')], family).map(one => one.sessionId)).toEqual(['local_gone'])
  expect(types([task('x1', 'local_helper')])).not.toContain('worker')
  expect(types([task('x1', 'local_gone')])).toContain('worker')
  expect(familyRows(familyOf(ROOT, LEAD)).ledger).toHaveLength(2)
})

test("a task the coordinator ran as a session is left out of the ORCH node's members when that session is drawn, at the top and inside a sub-session; one whose session is not drawn stays", () => {
  const task = (id: string, sessionId?: string, agentId?: string) => ({ id, role: 'builder', objective: `Do ${id}`, deps: [], status: 'running' as const, requested: { model: 'm', effort: 'e' }, createdAt: 1, ...(sessionId === undefined ? {} : { runAs: 'session' as const, sessionId }), ...(agentId === undefined ? {} : { agentId }) })
  const members = (tree: ReturnType<typeof familyTree>, key: string) => {
    const node = tree.find(one => one.key === key)
    return node === undefined ? [] : [...node.running, ...node.completed].map(one => one.taskId).sort()
  }
  // At the top: this session's ledger has T1 (a subagent), T2 (a session that is drawn) and T3 (a session that is not listed).
  const input: SessionInput = { ...rootInput(), ledger: [task('T1', undefined, 'a1'), task('T2', 'local_build'), task('T3', 'local_gone')], rows: [] }
  const top = familyTree(input, familyOf(ROOT))
  expect(members(top, 'orch')).toEqual(['T1', 'T3'])
  // Without the family the same ledger keeps T2 (0.15.1's frame).
  expect(members(familyTree(input, []), 'orch')).toEqual(['T1', 'T2', 'T3'])
  // The steps and counts are not doubled: the top node's counts have one task fewer.
  expect(top.find(node => node.key === 'orch')!.progress.total).toBe(familyTree(input, []).find(node => node.key === 'orch')!.progress.total - 1)

  // Inside a sub-session: the lead's own ledger runs the reviewer as a session and one that is not listed.
  const lead = familyOf(ROOT, LEAD)[0]!
  const inside: FamilyMember[] = [{ ...lead, rows: { ...lead.rows!, ledger: [...lead.rows!.ledger!, task('T3', 'local_helper'), task('T4', 'local_gone')] } }, { id: 'local_helper', startedBy: 'local_lead', title: 'Helper', isLive: true, isArchived: false, state: 'working' }]
  const tree = familyTree(rootInput(), inside)
  expect(members(tree, 'local_lead:orch')).toEqual(['T1', 'T2', 'T4'])
  expect(tree.map(node => node.key)).toContain('local_helper')
  const noHelper = familyTree(rootInput(), [inside[0]!])
  expect(members(noHelper, 'local_lead:orch')).toEqual(['T1', 'T2', 'T3', 'T4'])
})

test('the tree: this session first, then each started session and everything under it, depth-first, keys prefixed, no agent id to open', () => {
  const tree = familyTree(rootInput(), familyOf(ROOT))
  const sessions = tree.filter(node => node.kind === 'session')
  expect(sessions.map(node => `${node.depth}:${node.key}`).sort()).toEqual(['1:local_build', '1:local_review', '2:local_docs', '2:local_lexer', '2:local_parser', '3:local_tests'])
  // Depth-first: a session's own subtree sits right after it.
  const at = (key: string) => tree.findIndex(node => node.key === key)
  expect(at('local_tests')).toBe(at('local_parser') + 1 + tree.filter(node => node.key.startsWith('local_parser:')).length)
  expect(at('local_parser')).toBeGreaterThan(at('local_build'))
  expect(tree[0]?.key).toBe('main')
  // Every key is unique, a member of a started session carries its session's prefix, and none of them offers a transcript.
  expect(new Set(tree.map(node => node.key)).size).toBe(tree.length)
  for (const node of tree.slice(1)) {
    expect(node.agentId).toBeUndefined()
    for (const member of [...node.running, ...node.completed]) {
      expect(member.agentId).toBeUndefined()
      expect(member.key.startsWith('local_')).toBe(true)
    }
  }
  const tests = tree.find(node => node.key === 'local_tests')!
  expect(tests).toMatchObject({ name: 'Test the parser', status: 'idle', badge: { word: 'NEEDS YOU' } })
  expect(tests.spent).toMatchObject({ usd: 3 })
  expect(tree.find(node => node.key === 'local_docs')).toMatchObject({ status: 'completed', isActive: false })
  // A subagent of a started session is a member of that session, not of this one.
  expect(tree[0]!.running.length + tree[0]!.completed.length).toBe(0)
})

test("with no family the tree is this session's, exactly", () => {
  const input = inputFor('local_build').input
  expect(familyTree(input, [])).toEqual(sessionTree(input))
  expect(arcs(familyTree(input, []))).toEqual(arcs(sessionTree(input)))
})

// The owner's tree (seven sessions, four levels): each pane adds up its own rows and every session below it.
test("the top pane's cost, tokens and agents are the sum of all seven, the middle session's of its four, a leaf's its own", () => {
  const pane = (host: string) => {
    const own = host === ROOT ? { input: rootInput(), main: { model: 'claude-opus-5-5', usd: 5, byModel: { 'opus-5-5': { tokens: 10, usd: 5 } } } } : inputFor(host)
    const list = arcs(familyTree(own.input, familyOf(host)), { main: own.main })
    return { list, centre: list[0]! }
  }
  // The root is not in the fixture's list: its own main loop spent 5.
  const top = pane(ROOT)
  const all = sumOf(ALL)
  near(top.centre.spend.usd, all.usd + 5)
  expect(top.centre.tokens).toBe(all.tokens)
  expect(chartAgents(top.list)).toBe(all.agents)

  const middle = pane('local_build')
  const four = sumOf(BELOW_BUILD)
  near(middle.centre.spend.usd, four.usd)
  expect(middle.centre.tokens).toBe(four.tokens)
  expect(chartAgents(middle.list)).toBe(four.agents)

  const leaf = pane('local_tests')
  const own = sumOf(['local_tests'])
  near(leaf.centre.spend.usd, own.usd)
  expect(leaf.centre.tokens).toBe(own.tokens)
  expect(chartAgents(leaf.list)).toBe(own.agents)
  expect(leaf.list.filter(arc => arc.isStarted)).toEqual([])

  // The top pane's arcs hold the middle one's: a session's arc is what it and everything it started hold.
  const buildArc = top.list.find(arc => arc.key === 'local_build')!
  near(buildArc.spend.usd, four.usd)
  expect(buildArc.tokens).toBe(four.tokens)
  // Steps: the build session's list (1/3) and each agent below it; the centre holds them all.
  expect(top.centre.progress.total).toBe(top.list.filter(arc => arc.depth === 1 && arc.parent === 'main').reduce((n, arc) => n + arc.progress.total, 0))
  expect(sessionSteps(rootInput(), undefined, familyOf(ROOT))).toEqual({ done: top.centre.progress.done, total: top.centre.progress.total })
})

test('every arc lies within its parent, at each level, and every outermost arc in the chart has the same angle', () => {
  const list = arcs(familyTree(rootInput(), familyOf(ROOT)))
  expect(Math.max(...list.map(arc => arc.depth))).toBeGreaterThanOrEqual(4)
  for (const arc of list) {
    if (arc.parent === undefined) continue
    const parent = list.find(one => one.key === arc.parent)!
    expect(arc.start, arc.key).toBeGreaterThanOrEqual(parent.start - 1e-12)
    expect(arc.end, arc.key).toBeLessThanOrEqual(parent.end + 1e-12)
    expect(arc.depth).toBe(parent.depth + 1)
  }
  // A sub-session's own members and the sessions it started are its children, tiling its span.
  const parser = list.find(arc => arc.key === 'local_parser')!
  const kids = list.filter(arc => arc.parent === 'local_parser')
  expect(kids.map(arc => arc.key).sort()).toEqual(['local_parser:local_parser-agent-1', 'local_parser:local_parser-agent-2', 'local_tests'].sort())
  near(kids.reduce((sum, kid) => sum + kid.end - kid.start, 0), parser.end - parser.start)
  // The outermost arcs (those with nothing drawn outside them) all have one angle, wherever they sit.
  const leaves = list.filter(arc => !list.some(other => other.parent === arc.key))
  expect(leaves.length).toBeGreaterThan(6)
  const angle = (leaves[0]!.end - leaves[0]!.start)
  for (const leaf of leaves) near(leaf.end - leaf.start, angle)
  near(angle * leaves.length, 1)
  // So the builder, with four of the six sub-sessions below it, has a larger slice than the reviewer, not half the turn each.
  const first = list.filter(arc => arc.parent === 'main' && arc.isStarted)
  expect(first.map(arc => arc.key).sort()).toEqual(['local_build', 'local_review'])
  const [build, review] = [first.find(arc => arc.key === 'local_build')!, first.find(arc => arc.key === 'local_review')!]
  expect(build.end - build.start).toBeGreaterThan(2 * (review.end - review.start))
})

test('without a started session the shares are equal, as in 0.15.1', () => {
  const list = arcs(familyTree(inputFor('local_tests').input, []))
  const members = list.filter(arc => arc.parent === 'main')
  expect(members).toHaveLength(1)
  const input = inputFor('local_build').input
  const two = arcs(familyTree({ ...input, rows: [...input.rows, { ...input.rows[0]!, id: 'x3' }, { ...input.rows[0]!, id: 'x4' }] }, []))
  for (const arc of two.filter(one => one.parent === 'main')) near(arc.end - arc.start, 0.25)
})

test("a started session adds its own task list's steps and its own main loop's spend, as the centre does", () => {
  const list = arcs(familyTree(rootInput(), familyOf(ROOT)))
  const build = list.find(arc => arc.key === 'local_build')!
  // Its list is 1/3; its two agents ended (1/1 each); the parser, lexer and tests below it add theirs.
  const below = list.filter(arc => arc.parent === 'local_build' && arc.isStarted)
  const own = 3 + 2
  expect(build.progress.total).toBe(own + below.reduce((n, arc) => n + arc.progress.total, 0))
  expect(build.progress.done).toBe(1 + 2 + below.reduce((n, arc) => n + arc.progress.done, 0))
  // Its own loop's $2 is in its spend beside its agents', and its model is the arc's.
  expect(build.model).toBe('claude-opus-5-5')
  near(build.spend.usd, sumOf(BELOW_BUILD).usd)
})

test("the KPI's own share is the centre less each session it started", () => {
  const list = arcs(familyTree(rootInput(), familyOf(ROOT)), { main: { usd: 5, model: 'claude-opus-5-5' } })
  const own = ownRollOf(list, 'main')!
  near(own.spend.usd, 5)
  expect(own.tokens).toBe(0)
  const build = ownRollOf(list, 'local_build')!
  near(build.spend.usd, 2 + 0.5 + 1)
  expect(build.tokens).toBe(3_000)
  expect(ownRollOf(list, 'nothing')).toBeUndefined()
  // A running count: the agents of the family and each session that works.
  expect(chartRunning(list)).toBe(1)
  expect(familyRunning(familyOf(ROOT))).toBe(3)
  expect(familyRows(familyOf(ROOT)).rows).toHaveLength(sumOf(ALL).agents)
})

test('a missing row, a malformed answer and a session closed with rows running each build a tree without an error', () => {
  const noRows: FamilyMember = { id: 'local_n', startedBy: ROOT, title: '  ', isLive: false, isArchived: false }
  const tree = familyTree(rootInput(), [noRows, { ...noRows, id: 'local_m', startedBy: 'local_n', title: 'child' }])
  expect(tree.map(node => `${node.depth}:${node.name}`)).toEqual(['0:THIS SESSION', '1:untitled session', '2:child'])
  const list = arcs(tree)
  expect(list.find(arc => arc.key === 'local_n')).toMatchObject({ progress: { done: 0, total: 0 }, tokens: 0 })
  // A member whose parent is not in the list is drawn under this session.
  expect(familyTree(rootInput(), [{ ...noRows, startedBy: 'local_unknown' }]).map(node => node.depth)).toEqual([0, 1])
  // A cycle among members (the list never builds one) still ends.
  const loop = familyTree(rootInput(), [{ ...noRows, id: 'local_p', startedBy: 'local_q' }, { ...noRows, id: 'local_q', startedBy: 'local_p' }])
  expect(loop).toHaveLength(1)
})

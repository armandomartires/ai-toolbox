import { expect, test } from 'claude-code/testing'
import type { AgentInfo } from 'claude-code'

import type { AgentRow, OrchTask } from '../types'
import {
  activityLine,
  agentKey,
  alertText,
  applyPlan,
  assignTones,
  callEnded,
  callStarted,
  endedBadly,
  headCaption,
  iconOf,
  ledgerBadge,
  mainCounted,
  markAlerted,
  memberCaption,
  memberTone,
  mergeListed,
  nextTone,
  ORCH,
  outcomeOf,
  progressOf,
  recordRun,
  runKey,
  runningText,
  sessionTree,
  spawnedRow,
  spendOf,
  summarizeCall,
  taskChange,
  tokensOf,
  toneToken,
  trimTree,
  turnCounted,
  turnEnded,
  turnStarted,
} from './model'

const row = (id: string, status: string, more: Partial<AgentRow> = {}): AgentRow => ({
  id,
  type: 'Explore',
  description: id,
  status,
  startedAt: 0,
  calls: 0,
  tokens: 0,
  ...more,
})

const task = (id: string, status: OrchTask['status'], more: Partial<OrchTask> = {}): OrchTask => ({
  id,
  role: 'builder',
  objective: `do ${id}`,
  deps: [],
  status,
  requested: { model: 'sonnet', effort: 'medium' },
  createdAt: 0,
  ...more,
})

test('a spawn opens a running row, which a list merge keeps up to date', () => {
  const spawned = spawnedRow([row('a', 'completed')], { id: 'b', type: 'Plan', description: 'plan it', runId: 'wf_1' }, 10)
  expect(spawned[1]).toMatchObject({ id: 'b', status: 'running', startedAt: 10, runId: 'wf_1' })

  const listed: AgentInfo[] = [
    { id: 'b', type: 'Plan', description: 'plan it', status: 'completed' },
    { id: 'c', type: 'Explore', description: 'look', status: 'running', parentId: 'b', name: 'T1', spawnedBy: 'task-orchestrator' },
  ]
  const merged = mergeListed(spawned, listed, 25)
  expect(merged.find(one => one.id === 'b')).toMatchObject({ status: 'completed', startedAt: 10, endedAt: 25, runId: 'wf_1' })
  expect(merged.find(one => one.id === 'c')).toMatchObject({ status: 'running', startedAt: 25, parentId: 'b', name: 'T1', spawnedBy: 'task-orchestrator' })
  // A row the list no longer names stays, and an end time is kept once set.
  expect(mergeListed(merged, [], 99).map(one => one.id)).toEqual(['a', 'b', 'c'])
  expect(mergeListed(merged, [listed[0]!], 99).find(one => one.id === 'b')?.endedAt).toBe(25)
})

test('a session and a subagent each have one icon; it pulses only while it runs, and an unfinished end is a badge', () => {
  expect(iconOf('agent', 'completed', 0)).toBe('■')
  expect(iconOf('session', 'completed', 0)).toBe('⬢')
  // Running: solid on an even frame, hollow on an odd one.
  expect(iconOf('agent', 'running', 0)).toBe('■')
  expect(iconOf('agent', 'running', 1)).toBe('□')
  expect(iconOf('session', 'running', 1)).toBe('⬡')
  // Waiting to run: hollow and still. Ended: solid and still.
  expect(iconOf('agent', 'pending', 1)).toBe('□')
  expect(iconOf('agent', 'pending', 2)).toBe('□')
  expect(iconOf('agent', 'completed', 1)).toBe('■')
  expect(iconOf('agent', 'failed', 1)).toBe('■')
  expect([outcomeOf('completed'), outcomeOf('failed'), outcomeOf('killed'), outcomeOf('running')]).toEqual([
    undefined,
    { status: 'critical', word: 'FAILED' },
    { status: 'offline', word: 'STOPPED' },
    undefined,
  ])
  expect([ledgerBadge('blocked'), ledgerBadge('partial'), ledgerBadge('failed'), ledgerBadge('cancelled'), ledgerBadge('completed')]).toEqual([
    { status: 'caution', word: 'BLOCKED' },
    { status: 'caution', word: 'PARTIAL' },
    { status: 'critical', word: 'FAILED' },
    { status: 'offline', word: 'CANCELLED' },
    undefined,
  ])
})

test('each new session takes the least used tone, this session holding cyan; none is amber or red', () => {
  expect(nextTone({})).toBe(1)
  expect(nextTone({ a: 1 })).toBe(2)
  expect(nextTone({ a: 1, b: 2, c: 3, d: 4 })).toBe(0)
  expect(toneToken({}, 'main')).toBe('cyan')
  expect(toneToken({ x: 1 }, 'x')).toBe('violet')
  expect(['amber', 'red', 'status-caution', 'status-critical'].some(token => [0, 1, 2, 3, 4].map(i => toneToken({ x: i }, 'x')).includes(token as never))).toBe(false)
})

test('a run, the orchestrator and a delegating agent become sessions in start order; a worker never does', () => {
  const rows = [
    row('lead', 'running', { startedAt: 30, tasks: [{ id: '1', text: 's', status: 'pending' }] }),
    row('parent', 'running', { startedAt: 40 }),
    row('kid', 'running', { startedAt: 41, parentId: 'parent' }),
    row('w1', 'running', { startedAt: 5, tasks: [{ id: '1', text: 's', status: 'pending' }] }),
    row('plain', 'running', { startedAt: 1 }),
  ]
  const tones = assignTones({}, rows, [{ id: 'wf_1', name: 'review', startedAt: 20 }], [task('T1', 'running', { agentId: 'w1', createdAt: 10 })])
  expect(tones).toEqual({ [ORCH]: 1, [runKey('wf_1')]: 2, [agentKey('lead')]: 3, [agentKey('parent')]: 4 })
  // Kept once given, and the same object when nothing changed.
  expect(assignTones(tones, rows, [{ id: 'wf_1', name: 'review', startedAt: 20 }], [task('T1', 'running', { agentId: 'w1' })])).toBe(tones)
})

test('the tree: this session, its sub-sessions under their owners, each with its members and progress', () => {
  const rows = [
    row('a', 'completed', { startedAt: 1, endedAt: 4 }),
    row('b', 'running', { startedAt: 2 }),
    row('parent', 'running', { startedAt: 3, type: 'general-purpose', description: 'split it' }),
    row('kid', 'completed', { startedAt: 4, parentId: 'parent', endedAt: 9 }),
    row('wfa', 'running', { startedAt: 5, runId: 'wf_1' }),
    row('wfb', 'failed', { startedAt: 6, runId: 'wf_1', endedAt: 8 }),
    row('w1', 'running', { startedAt: 7, spawnedBy: 'task-orchestrator' }),
    row('old', 'failed', { startedAt: 6, spawnedBy: 'task-orchestrator', endedAt: 7 }),
  ]
  const runs = [{ id: 'wf_1', name: 'review', ownerId: 'parent', startedAt: 5 }]
  const ledger = [
    task('T1', 'running', { agentId: 'w1', observed: { model: 'sonnet', effort: 'high', at: 8 } }),
    task('T2', 'blocked', { agentId: 'gone', endedAt: 9 }),
    task('T3', 'queued', { deps: ['T1', 'T2'] }),
  ]
  const tones = assignTones({}, rows, runs, ledger)
  const tree = sessionTree({ rows, runs, tones, tasks: [], ledger, policy: 'balanced', isOrchOn: true })
  expect(tree.map(node => [node.name, node.depth])).toEqual([
    ['THIS SESSION', 0],
    ['general-purpose · split it', 1],
    ['WF review', 2],
    ['ORCH BALANCED', 1],
  ])
  const [main, parent, run, orch] = tree
  expect(main?.running.map(m => m.key)).toEqual(['b'])
  expect(main?.completed.map(m => m.key)).toEqual(['a'])
  expect(main?.progress).toEqual({ done: 1, total: 2, unit: 'AGENTS' })
  expect(main?.status).toBe('running')
  expect(parent?.completed.map(m => m.key)).toEqual(['kid'])
  expect(parent?.progress).toEqual({ done: 1, total: 1, unit: 'AGENTS' })
  expect(run?.progress).toEqual({ done: 1, total: 2, unit: 'AGENTS' })
  expect(run?.completed[0]?.badge).toEqual({ status: 'critical', word: 'FAILED' })
  // The orchestrator's members are its ledger tasks, in ledger order, then earlier attempts.
  expect(orch?.progress).toEqual({ done: 1, total: 3, unit: 'TASKS' })
  expect(orch?.running.map(m => m.label)).toEqual(['T1 · builder · do T1', 'T3 · builder · do T3'])
  expect(orch?.running[0]).toMatchObject({ agentId: 'w1', status: 'running', settings: 'sonnet/high' })
  expect(orch?.running[1]).toMatchObject({ agentId: undefined, status: 'pending', waits: ['T1', 'T2'] })
  expect(orch?.completed.map(m => [m.label, m.badge?.word])).toEqual([
    ['T2 · builder · do T2', 'BLOCKED'],
    ['Explore · old', 'FAILED'],
  ])
  // A worker's row moved under the orchestrator: it is not also under this session.
  expect(tree.flatMap(node => [...node.running, ...node.completed]).filter(m => m.agentId === 'w1').length).toBe(1)
  expect(memberTone({ rows, runs, tones, tasks: [], ledger }, 'w1')).toBe(toneToken(tones, ORCH))
  expect(memberTone({ rows, runs, tones, tasks: [], ledger }, 'b')).toBe('cyan')

  // This session's own task list is its progress; an empty ledger draws no orchestrator.
  const plain = sessionTree({ rows: [row('a', 'running')], runs: [], tones: {}, tasks: [{ id: '1', text: 'x', status: 'completed' }, { id: '2', text: 'y', status: 'pending' }], ledger: [] })
  expect(plain.map(node => node.name)).toEqual(['THIS SESSION'])
  expect(plain[0]?.progress).toEqual({ done: 1, total: 2, unit: 'STEPS' })
  // The session is open while it has no running member: idle, never done.
  expect(plain[0]?.status).toBe('running')
  expect(sessionTree({ rows: [row('a', 'completed')], runs: [], tones: {}, tasks: [], ledger: [] })[0]?.status).toBe('idle')
  expect(sessionTree({ rows: [], runs: [], tones: {}, tasks: [], ledger: [] })[0]?.status).toBe('idle')
  expect(sessionTree({ rows, runs, tones, tasks: [], ledger, isOrchOn: false }).find(node => node.kind === 'orch')?.name).toBe('ORCH BALANCED · OFF')
})

test('a member caption says its own steps, what it is doing, its settings, or what it waits on', () => {
  const runner = row('w', 'running', { calls: 2, tasks: [{ id: '1', text: 'a', status: 'completed' }, { id: '2', text: 'b', status: 'in_progress' }] })
  expect(memberCaption({ key: 'w', label: '', status: 'running', isActive: true, row: runner, settings: 'sonnet/high' }, 0)).toBe('1/2 STEPS · 2 CALLS · sonnet/high')
  expect(memberCaption({ key: 'q', label: '', status: 'pending', isActive: true, waits: ['T1'] }, 0)).toBe('WAITS ON T1')
  expect(memberCaption({ key: 'q', label: '', status: 'pending', isActive: true, waits: [] }, 0)).toBe('QUEUED')
  expect(memberCaption({ key: 'd', label: '', status: 'completed', isActive: false, row: row('d', 'completed', { calls: 3, tokens: 1200 }) }, 0)).toBe('3 CALLS · 1.2k TOK')
  expect(memberCaption({ key: 'd', label: '', status: 'completed', isActive: false, row: row('d', 'completed') }, 0)).toBe('')
})

test('a subagent ends on its turn.complete, a lagging list does not reopen it, a new turn does; a teammate is left to the list', () => {
  const rows = [row('w', 'running', { runId: 'wf_1' }), row('x', 'running'), row('t', 'running', { isTeammate: true })]
  expect(turnEnded(rows, 'w', 'answer', 9)[0]).toMatchObject({ status: 'completed', endedAt: 9, isTurnEnded: true })
  expect(turnEnded(rows, 'w', 'aborted', 9)[0]?.status).toBe('killed')
  expect(turnEnded(rows, 'w', 'error', 9)[0]?.status).toBe('failed')
  expect(turnEnded(rows, 'x', 'answer', 9)[1]).toMatchObject({ status: 'completed', endedAt: 9 })
  expect(turnEnded(rows, 't', 'answer', 9)[2]?.status).toBe('running')

  const ended = turnEnded(rows, 'x', 'answer', 9)
  // The list still says running: kept ended, end time kept.
  const lagging = mergeListed(ended, [{ id: 'x', type: 'Explore', description: 'x', status: 'running', name: 'n' }], 20)
  expect(lagging[1]).toMatchObject({ status: 'completed', endedAt: 9, name: 'n' })
  // The list's own end word wins over the turn's, the end time stays the turn's.
  expect(mergeListed(ended, [{ id: 'x', type: 'Explore', description: 'x', status: 'killed' }], 20)[1]).toMatchObject({ status: 'killed', endedAt: 9 })
  // A new turn runs it again, and the list may then end it.
  const woken = turnStarted(lagging, 'x')
  expect(woken[1]).toMatchObject({ status: 'running', endedAt: undefined, isTurnEnded: undefined })
  expect(mergeListed(woken, [{ id: 'x', type: 'Explore', description: 'x', status: 'running' }], 30)[1]?.status).toBe('running')
  // A teammate is known from the list's teammateId.
  expect(mergeListed([], [{ id: 'm', type: 'teammate', description: 'm', status: 'idle', teammateId: 'm@team' }], 1)[0]?.isTeammate).toBe(true)

  let runs = recordRun([], { id: 'wf_1', startedAt: 3 })
  expect(runs).toEqual([{ id: 'wf_1', name: 'workflow', ownerId: undefined, startedAt: 3 }])
  runs = recordRun(runs, { id: 'wf_1', name: 'review', ownerId: 'lead', startedAt: 7 })
  expect(runs).toEqual([{ id: 'wf_1', name: 'review', ownerId: 'lead', startedAt: 3 }])
})

test('task tools change a loop\'s list: TodoWrite, TaskCreate/TaskUpdate, the plan tools', () => {
  const todo = taskChange('TodoWrite', { todos: [{ content: 'a', activeForm: 'doing a', status: 'in_progress' }, { content: 'b', status: 'pending' }] }, {})
  let list = todo!([])
  expect(list).toEqual([{ id: '1', text: 'doing a', status: 'in_progress' }, { id: '2', text: 'b', status: 'pending' }])
  list = taskChange('TaskCreate', { subject: 'c' }, { task: { id: '9' } })!(list)
  list = taskChange('TaskUpdate', { taskId: '9', status: 'completed' }, {})!(list)
  expect(list[2]).toEqual({ id: '9', text: 'c', status: 'completed' })
  list = taskChange('TaskUpdate', { taskId: '9', status: 'deleted' }, {})!(list)
  expect(list.length).toBe(2)
  expect(taskChange('mcp__x__update_plan', { items: [{ content: 'p', status: 'pending' }] }, {})!(list)).toEqual([{ id: '1', text: 'p', status: 'pending' }])
  expect(taskChange('mcp__x__wrap_up', {}, {})!([{ id: '1', text: 'a', status: 'completed' }, { id: '2', text: 'b', status: 'in_progress' }]).every(one => one.status === 'completed')).toBe(true)
  expect(taskChange('TaskCreate', { subject: 'c' }, {})).toBeUndefined()
  expect(taskChange('Bash', {}, {})).toBeUndefined()
})

// S011.T029, seen live 2026-12-11: a turn that ends mid-plan calls wrap_up, and the app keeps the open steps open.
test('wrap_up with steps still pending leaves the plan as it was', () => {
  const plan = [
    { id: '1', text: 'a', status: 'completed' as const },
    { id: '2', text: 'b', status: 'completed' as const },
    { id: '3', text: 'c', status: 'in_progress' as const },
    { id: '4', text: 'd', status: 'pending' as const },
  ]
  expect(taskChange('mcp__ccd_turn__wrap_up', { recap: 'r' }, {})!(plan)).toEqual(plan)
})

test('update_plan items, advance, done and start follow the app', () => {
  let list = applyPlan([], {
    items: [
      { content: 'a', status: 'in_progress' },
      { content: 'b', status: 'pending' },
      { content: 'c', status: 'pending' },
    ],
  })
  expect(progressOf(list)).toEqual({ done: 0, total: 3, current: 'a' })
  list = applyPlan(list, { advance: true })
  expect(list.map(task => task.status)).toEqual(['completed', 'in_progress', 'pending'])
  list = applyPlan(list, { done: [2], start: 3 })
  expect(progressOf(list)).toEqual({ done: 2, total: 3, current: 'c' })
})

test('a call is summarized by its main argument, and the row counts it', () => {
  expect(summarizeCall('Bash', { command: 'ls  -la\n  /tmp' })).toEqual({ tool: 'Bash', detail: 'ls -la /tmp' })
  expect(summarizeCall('Read', { file_path: '/p/a.ts' })).toEqual({ tool: 'Read', detail: '/p/a.ts' })
  expect(summarizeCall('Grep', { pattern: 'x' }).detail).toBe('x')
  expect(summarizeCall('Agent', { description: 'look' }).detail).toBe('look')
  expect(summarizeCall('TodoWrite', { todos: [] }).detail).toBe('')
  expect(summarizeCall('Bash', { command: 'a'.repeat(50) }, 10).detail).toBe('aaaaaaaaa…')

  let rows = [row('a', 'running')]
  rows = callStarted(rows, 'a', { tool: 'Bash', detail: 'ls', since: 100 })
  expect(activityLine(rows[0]!, 1_000)).toBe('Bash: ls · 0 CALLS')
  expect(activityLine(rows[0]!, 9_100)).toBe('Bash: ls (9s) · 0 CALLS')
  rows = callEnded(rows, 'a')
  expect(rows[0]).toMatchObject({ calls: 1, activity: undefined })
  expect(callEnded(rows, 'zz')).toEqual(rows)
  expect(tokensOf({ input_tokens: 1000, output_tokens: 200, cache_read_input_tokens: 0, cache_creation_input_tokens: 0 })).toBe(1200)
  expect(tokensOf({ input_tokens: 5 })).toBe(5)
  expect(tokensOf(undefined)).toBe(0)
  rows = turnCounted(rows, 'a', 1200, 'm1')
  expect(rows[0]).toMatchObject({ tokens: 1200, model: 'm1' })
  expect(activityLine(rows[0]!, 0)).toBe('1 CALL · 1.2k TOK')
  expect(activityLine(turnCounted(rows, 'a', 2_000_000)[0]!, 0)).toBe('1 CALL · 2M TOK')
  // The fields survive a list merge, and the activity leaves with the status.
  const merged = mergeListed(rows, [{ id: 'a', type: 'Explore', description: 'a', status: 'completed' }], 5)
  expect(merged[0]).toMatchObject({ calls: 1, tokens: 1200, model: 'm1', activity: undefined })
  expect(spawnedRow([], { id: 'b', type: 'Plan', description: 'p', model: 'm2' }, 1)[0]).toMatchObject({ model: 'm2', calls: 0, tokens: 0 })
})

test('a failed or stopped agent is alerted once', () => {
  const before = [row('a', 'running'), row('b', 'running'), row('c', 'completed')]
  const after = [row('a', 'failed'), row('b', 'killed'), row('c', 'failed'), row('d', 'failed')]
  expect(endedBadly(before, after).map(one => one.id)).toEqual(['a', 'b', 'd'])
  const marked = markAlerted(after, ['a', 'b', 'd'])
  expect(endedBadly(after, marked)).toEqual([])
  expect(alertText({ ...row('a', 'failed'), startedAt: 0, endedAt: 72_000 })).toBe('EXPLORE · a · FAILED 00:01:12')
  expect(alertText({ ...row('b', 'killed'), startedAt: 0, endedAt: 5_000 })).toBe('EXPLORE · b · STOPPED 00:00:05')
  expect([runningText(0), runningText(1), runningText(2)]).toEqual([undefined, '1 AGENT RUNNING', '2 AGENTS RUNNING'])
})

test('a tree too tall for its budget loses members, never a head or a ledger task, and says how many', () => {
  const rows = Array.from({ length: 6 }, (_, i) => row(`m${i}`, 'completed', { startedAt: i, endedAt: i + 1, description: `m${i}` }))
  const ledger = [task('T1', 'queued'), task('T2', 'queued')]
  const tree = sessionTree({ rows, runs: [], tones: { [ORCH]: 1 }, tasks: [], ledger })
  const { shown, lines } = trimTree(tree, 10, 0)
  // Two heads at 2 lines and two ledger tasks at 2 (a queued task has a caption): 8 fixed, 2 left: one member and its "+N more".
  expect(shown.get(ORCH)?.members.map(m => m.key)).toEqual(['task-T1', 'task-T2'])
  expect(shown.get('main')).toEqual({ members: [expect.objectContaining({ key: 'm5' })], hidden: 5 })
  expect(lines).toBe(10)
  // A budget below the fixed lines still draws every head and task.
  expect(trimTree(tree, 0, 0).shown.get('main')?.hidden).toBe(6)
  expect(trimTree(tree, 0, 0).shown.get(ORCH)?.members.length).toBe(2)
})

test('the budget is shared: a long session does not starve a run\'s running member, and "+N more" is paid for', () => {
  const rows = [
    ...Array.from({ length: 8 }, (_, i) => row(`m${i}`, 'completed', { startedAt: i, endedAt: i + 1, description: `m${i}` })),
    row('f1', 'running', { startedAt: 20, runId: 'wf_1', description: 'f1' }),
  ]
  const runs = [{ id: 'wf_1', name: 'review', startedAt: 20 }]
  const tree = sessionTree({ rows, runs, tones: {}, tasks: [], ledger: [] })
  // Two heads: 4 lines fixed; 6 left. The running member comes first, then ended ones, one line each.
  const { shown, lines } = trimTree(tree, 10, 0)
  expect(shown.get(runKey('wf_1'))?.members.map(m => m.key)).toEqual(['f1'])
  expect(shown.get(runKey('wf_1'))?.hidden).toBe(0)
  // 6 left, 1 for the running member, 1 held for "+N more": 4 ended members drawn, 4 hidden.
  expect(shown.get('main')?.members.length).toBe(4)
  expect(shown.get('main')?.hidden).toBe(4)
  expect(lines).toBe(10)
})

test('ledger tasks interleaved with agent members are all kept, and the other members fill what is left', () => {
  const rows = [row('r1', 'running', { startedAt: 1, spawnedBy: 'task-orchestrator' }), row('e1', 'completed', { startedAt: 1, endedAt: 2, spawnedBy: 'task-orchestrator' })]
  const ledger = [task('T1', 'queued'), task('T2', 'queued')]
  const tree = sessionTree({ rows, runs: [], tones: { [ORCH]: 1 }, tasks: [], ledger })
  const orch = tree.find(node => node.kind === 'orch')!
  expect(orch.running.map(m => m.taskId)).toEqual(['T1', 'T2', undefined])
  const roomy = trimTree(tree, 20, 0).shown.get(ORCH)!
  expect(roomy.members.map(m => m.key)).toEqual(['task-T1', 'task-T2', 'r1', 'e1'])
  const tight = trimTree(tree, 0, 0).shown.get(ORCH)!
  expect(tight.members.map(m => m.key)).toEqual(['task-T1', 'task-T2'])
  expect(tight.hidden).toBe(2)
})

test('a head is charged a caption line only when it draws one', () => {
  const tree = sessionTree({ rows: [row('p', 'running', { calls: 3, type: 'general-purpose' })], runs: [], tones: {}, tasks: [], ledger: [] })
  const lines = trimTree(tree, 99, 0).lines
  // The main head (2) and the member (1 + its caption line): the member is the only row.
  expect(lines).toBe(2 + 2)
  expect(headCaption(tree[0]!, 0)).toBe('')
})

test('a session with a running or queued member is never done, in its own row or this session\'s', () => {
  // A sub-session whose own row ended while its child still runs.
  const rows = [row('lead', 'completed', { startedAt: 1, endedAt: 5, type: 'general-purpose' }), row('kid', 'running', { startedAt: 2, parentId: 'lead' })]
  const tones = assignTones({}, rows, [], [])
  const open = sessionTree({ rows, runs: [], tones, tasks: [], ledger: [] })
  const lead = open.find(node => node.kind === 'agent')
  expect(lead?.running.map(m => m.key)).toEqual(['kid'])
  expect(lead).toMatchObject({ status: 'running', isActive: true, endedAt: undefined })
  expect(open[0]?.status).not.toBe('completed')

  // The same with a background shell that runs after its agent ended.
  const bg = [{ id: 'b1', kind: 'shell', description: 'build', ownerId: 'lead', status: 'running', startedAt: 3 }]
  const shell = sessionTree({ rows: [rows[0]!], runs: [], tones, tasks: [], ledger: [], background: bg })
  expect(shell.find(node => node.kind === 'agent')).toMatchObject({ status: 'running', isActive: true })

  // A child sub-session that is itself active but has no members of its own still keeps its parent open.
  const nested = [rows[0]!, row('kid', 'running', { startedAt: 2, parentId: 'lead', type: 'general-purpose' }), row('grandkid', 'completed', { startedAt: 3, endedAt: 4, parentId: 'kid' })]
  const bare = sessionTree({ rows: nested, runs: [], tones: assignTones({}, nested, [], []), tasks: [], ledger: [] })
  expect(bare.find(node => node.agentId === 'kid')).toMatchObject({ isActive: true, running: [] })
  expect(bare.find(node => node.agentId === 'lead')).toMatchObject({ status: 'pending', isActive: true, endedAt: undefined })

  // Once its members end it is done again.
  const ended = sessionTree({ rows: [rows[0]!, row('kid', 'completed', { startedAt: 2, parentId: 'lead', endedAt: 4 })], runs: [], tones, tasks: [], ledger: [] })
  expect(ended.find(node => node.kind === 'agent')).toMatchObject({ status: 'completed', isActive: false })

  // A ledger run with a running or queued task is live, and this session is never done around it.
  const ledger = [task('T1', 'completed'), task('T2', 'running', { agentId: 'w2' }), task('T3', 'queued', { deps: ['T2'] })]
  const tree = sessionTree({ rows: [], runs: [], tones: {}, tasks: [{ id: '1', text: 'x', status: 'completed' }], ledger })
  expect(tree.find(node => node.kind === 'orch')).toMatchObject({ isActive: true, status: 'running' })
  expect(tree[0]?.status).not.toBe('completed')
  const waiting = sessionTree({ rows: [], runs: [], tones: {}, tasks: [], ledger: [task('T1', 'completed'), task('T3', 'queued', { deps: ['T1'] })] })
  expect(waiting.find(node => node.kind === 'orch')).toMatchObject({ isActive: true, status: 'pending' })
})

/** Dollars equal to a billionth: the kit has no toBeCloseTo. */
const near = (a: number | undefined, b: number) => expect(Math.abs((a ?? NaN) - b) < 1e-9).toBe(true)

// S019.T023: each turn's usage kept split, and priced at its own model.
const opusTurn = { input_tokens: 1_000_000, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 2_000_000, ephemeral_5m_input_tokens: 1_000_000, ephemeral_1h_input_tokens: 1_000_000, model: 'claude-opus-5-5' }

test('a turn adds its split and its cost at its own model to the row; turns add up, a model change included', () => {
  let rows = [row('a', 'running')]
  rows = turnCounted(rows, 'a', 3_000_000, 'claude-opus-5-5', opusTurn)
  // $4 input + $5 per 5m write + $8 per 1h write.
  expect(rows[0]).toMatchObject({ tokens: 3_000_000, model: 'claude-opus-5-5', usage: { input: 1_000_000, output: 0, cacheRead: 0, cacheWrite: 2_000_000, cacheWrite1h: 1_000_000 } })
  near(rows[0]!.usd, 17)
  // A second turn on Sonnet 5.5 is priced at Sonnet's rates, and the split keeps adding up.
  rows = turnCounted(rows, 'a', 1_000_000, 'claude-sonnet-5-5', { input_tokens: 0, output_tokens: 1_000_000, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, model: 'claude-sonnet-5-5' })
  near(rows[0]!.usd, 27)
  expect(rows[0]).toMatchObject({ model: 'claude-sonnet-5-5', usage: { input: 1_000_000, output: 1_000_000, cacheWrite: 2_000_000 } })
  expect(rows[0]!.unpricedTurns).toBeUndefined()
  // A turn with no usage changes neither.
  near(turnCounted(rows, 'a', 0, undefined)[0]!.usd, 27)
  // The fields survive a list merge and a re-spawn.
  const merged = mergeListed(rows, [{ id: 'a', type: 'Explore', description: 'a', status: 'completed' }], 5)
  expect(merged[0]).toMatchObject({ usage: rows[0]!.usage, usd: rows[0]!.usd })
  expect(spawnedRow(rows, { id: 'a', type: 'Explore', description: 'a' }, 9)[0]).toMatchObject({ usage: rows[0]!.usage, usd: rows[0]!.usd })
})

test('a turn on a model the table does not know is counted unpriced, its tokens still split', () => {
  const rows = turnCounted([row('a', 'running')], 'a', 10, 'm1', { input_tokens: 10, model: 'm1' })
  expect(rows[0]).toMatchObject({ unpricedTurns: 1, usage: { input: 10 } })
  expect(rows[0]!.usd).toBeUndefined()
  expect(spendOf(rows[0])).toEqual({ usd: 0, priced: 0, unpriced: 1 })
  expect(spendOf(turnCounted(rows, 'a', 1, 'opus', { output_tokens: 1_000_000, model: 'opus' })[0])).toEqual({ usd: 20, priced: 1, unpriced: 1 })
  expect(spendOf(undefined)).toEqual({ usd: 0, priced: 0, unpriced: 0 })
})

test('an agent with tokens no model record accounts for is unpriced, so the COST above it reads $x+', () => {
  // Seen live 2026-12-12: five agents counted before 0.14 (tokens, no model record) left the session's COST at a plain `$1.23`.
  expect(spendOf(row('old', 'completed', { tokens: 759_000 }))).toEqual({ usd: 0, priced: 0, unpriced: 1 })
  // Priced turns after earlier unrecorded ones: priced, and unpriced for the rest.
  expect(spendOf(row('mixed', 'running', { tokens: 300_000, usd: 1, byModel: { 'opus-5-5': { tokens: 100_000, usd: 1 } } }))).toEqual({ usd: 1, priced: 1, unpriced: 1 })
  // Every token recorded: priced only; a row with no tokens yet: nothing.
  expect(spendOf(row('new', 'completed', { tokens: 100_000, usd: 1, byModel: { 'opus-5-5': { tokens: 100_000, usd: 1 } } }))).toEqual({ usd: 1, priced: 1, unpriced: 0 })
  expect(spendOf(row('queued', 'running'))).toEqual({ usd: 0, priced: 0, unpriced: 0 })
})

test("the main loop's turns add to the session's own spend", () => {
  let main = mainCounted({}, opusTurn)
  expect(main).toMatchObject({ model: 'claude-opus-5-5', usage: { input: 1_000_000, cacheWrite1h: 1_000_000 } })
  near(main.usd, 17)
  main = mainCounted(main, { ...opusTurn, model: 'claude-opus-5-5' })
  near(main.usd, 34)
  expect(mainCounted(main, undefined)).toBe(main)
})

test('the status line adds the estimated total once something was priced', () => {
  expect(runningText(2, { usd: 1.234, priced: 2, unpriced: 0 })).toBe('2 AGENTS RUNNING · $1.23 EST.')
  expect(runningText(1, { usd: 1.234, priced: 1, unpriced: 1 })).toBe('1 AGENT RUNNING · $1.23+ EST.')
  expect(runningText(1, { usd: 0, priced: 0, unpriced: 1 })).toBe('1 AGENT RUNNING')
  expect(runningText(0, { usd: 9, priced: 1, unpriced: 0 })).toBeUndefined()
})

test('each turn adds its tokens and dollars under its own model, so a loop that changed model is split', () => {
  let rows = turnCounted([row('a', 'running')], 'a', 3_000_000, 'claude-opus-5-5', opusTurn)
  rows = turnCounted(rows, 'a', 1_000_000, 'claude-sonnet-5-5', { output_tokens: 1_000_000, model: 'claude-sonnet-5-5' })
  rows = turnCounted(rows, 'a', 10, 'm1', { input_tokens: 10, model: 'm1' })
  const by = rows[0]!.byModel!
  expect(Object.keys(by).sort()).toEqual(['m1', 'opus-5-5', 'sonnet-5-5'])
  expect(by['opus-5-5']!.tokens).toBe(3_000_000)
  near(by['opus-5-5']!.usd, 17)
  near(by['sonnet-5-5']!.usd, 10)
  expect(by.m1).toEqual({ tokens: 10 })
  // The main loop keeps its own, and both survive a list merge.
  expect(mainCounted({}, opusTurn).byModel?.['opus-5-5']?.tokens).toBe(3_000_000)
  expect(mergeListed(rows, [{ id: 'a', type: 'Explore', description: 'a', status: 'completed' }], 5)[0]!.byModel).toEqual(by)
})

test('a Haiku 5.5 turn past 100K of prompt is a lower bound: priced at the low rate, shown with +', () => {
  const rows = turnCounted([row('h', 'running')], 'h', 151_000, 'claude-haiku-5-5', { input_tokens: 150_000, output_tokens: 1_000, model: 'claude-haiku-5-5' })
  const one = rows[0]!
  near(one.usd, (150_000 * 0.1 + 1_000 * 0.5) / 1_000_000)
  expect(one.unpricedTurns).toBe(1)
  expect(one.byModel?.['haiku-5-5']?.isLowerBound).toBe(true)
  expect(runningText(1, spendOf(one))).toBe('1 AGENT RUNNING · $0.02+ EST.')
})

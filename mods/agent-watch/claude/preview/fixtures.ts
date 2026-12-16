// The fixtures the tests (hooks/*.test.tsx) and the preview scenes (preview/*.scene.tsx)
// share, so a scene draws exactly the state the tests assert on. Plain TS: only tests and
// scenes import it, never a hooks module (scripts/dev-mods.py skips preview/ when it copies
// a mod into a session).
import { mock } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput, EngineInterface, On, Register } from 'claude-code'

export type Said = { views: unknown[] }

/** A tool call's result when the test does not say: a Workflow launches run wf_1, anything else returns nothing. */
const WORKFLOW_OR_NOTHING = (call: Record<string, unknown>): unknown =>
  call.tool === 'Workflow' ? { status: 'async_launched', taskId: 't', runId: 'wf_1', workflowName: 'review' } : {}

/** The engine beneath the mod: a list of agents the test moves, and the views the mod asked for. */
export const engine = (on: On, listed: { value: AgentInfo[] }, tool: (call: Record<string, unknown>) => unknown = WORKFLOW_OR_NOTHING): Said => {
  const said: Said = { views: [] }
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.view', (_, e) => {
    said.views.push(e)
    return { value: {} }
  })
  on('ui.toast', () => ({ value: undefined }))
  on('ui.status', () => ({ value: undefined }))
  on('classic.SubagentStop', () => ({}))
  on('agent.list', () => ({ value: listed.value }))
  on('agent.spawn', (_, e) => ({ model: 'm', agentId: `id-${e.description}` }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('turn.complete', (_, e) => ({ text: e.answer }))
  on('turn.start', () => ({ turnId: 't' }))
  on('tool.call', (_, e) => ({ result: tool(e as unknown as Record<string, unknown>) }) as never)

  return said
}

// task-orchestrator as the engine holds it: an inline plugin that writes its
// ledger (the kit loads an inline register without its closure, so it is a
// literal inside it). T1 carries what task-orchestrator's own task has beyond the mirror (its report, its
// allowed files, its description): none of it may reach the store.
export const orchestrator: Register = on => {
  on('session.start', async ($, e, next) => {
    const task = { requested: { model: 'sonnet', effort: 'medium' }, deps: [] as string[], createdAt: 500 }
    await $.state.set({ plugin: 'task-orchestrator', key: 'policy' } as const, 'balanced')
    await $.state.set({ plugin: 'task-orchestrator', key: 'enabled' } as const, true)
    await $.state.set({ plugin: 'task-orchestrator', key: 'ledger' } as const, [
      { ...task, id: 'T1', role: 'builder', objective: 'Write the model', status: 'running', agentId: 'id-T1 builder', startedAt: 1_000, report: 'Wrote the model; 12 tests pass.', allowedFiles: ['src/model.ts'], description: 'The model, whole', observed: { model: 'claude-sonnet-5-5', effort: 'high', at: 1_100 } },
      { ...task, id: 'T2', role: 'reviewer', objective: 'Review it', status: 'blocked', startedAt: 600, endedAt: 900 },
      { ...task, id: 'T3', role: 'tester', objective: 'Test it', status: 'queued', deps: ['T1', 'T2'] },
    ])
    return next(e)
  })
}
export const TREE = { plugins: [{ name: 'task-orchestrator', register: orchestrator }] }

export const usage = (tokens: number) => ({ input_tokens: tokens, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, model: 'm1' })

/**
 * A session with a running agent of its own (2 calls), an orchestrator run (a
 * running worker, a blocked task, a queued one) and a Workflow run (one agent
 * running, one failed with 1.2k tokens): six agents, two of them ended.
 */
export const populate = async ($: EngineInterface, on: On) => {
  const clock = mock.clock(on, { now: 1_000 })
  const listed = { value: [] as AgentInfo[] }
  const said = engine(on, listed)
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  await $.agent.spawn({ prompt: 'p', description: 'Scan docs', subagentType: 'Explore' } as AgentSpawnInput)
  for (let i = 0; i < 2; i++) await $.tool.call({ tool: 'Bash', command: 'ls', agentId: 'id-Scan docs' })
  await $.agent.spawn({ prompt: 'p', description: 'T1 builder', subagentType: 'task-orchestrator:builder' } as AgentSpawnInput)
  await $.tool.call({ tool: 'Workflow', script: 'export const meta = {}' } as never)
  await $.agent.spawn({ prompt: 'p', description: 'review:code', subagentType: 'Explore', workflow: { runId: 'wf_1', agentIndex: 1 } } as AgentSpawnInput)
  await $.agent.spawn({ prompt: 'p', description: 'review:tests', subagentType: 'Explore', workflow: { runId: 'wf_1', agentIndex: 2 } } as AgentSpawnInput)
  listed.value = [
    { id: 'id-Scan docs', type: 'Explore', description: 'Scan docs', status: 'running' },
    { id: 'id-T1 builder', type: 'task-orchestrator:builder', description: 'T1 builder', status: 'running', name: 'T1', spawnedBy: 'task-orchestrator' },
  ]
  await clock.advance(1_000)
  await $.turn.complete({ agentId: 'id-review:tests', reason: 'error', answer: '', durationMs: 1, isAborted: false, turnId: 't1', usage: usage(1_200) })
  await clock.advance(3_000)

  return { clock, said }
}

/**
 * `populate`, then turns the price table knows (S019.T023): Scan docs one Opus 5.5 turn
 * ($4 in + $5 per 5m write + $8 per 1h write = $17), the main loop one ($0.40 of input).
 * review:tests stays unpriced (model m1), so the session's total reads $17.40+.
 */
export const priced = async ($: EngineInterface, on: On) => {
  const out = await populate($, on)
  const opus = { input_tokens: 1_000_000, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 2_000_000, ephemeral_5m_input_tokens: 1_000_000, ephemeral_1h_input_tokens: 1_000_000, model: 'claude-opus-5-5' }
  await $.turn.complete({ agentId: 'id-Scan docs', reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 't2', usage: opus })
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 't3', usage: { input_tokens: 100_000, output_tokens: 0, cache_read_input_tokens: 0, cache_creation_input_tokens: 0, model: 'claude-opus-5-5' } })
  return out
}

// ---- The sessions a session started (ADR-0076) ------------------------------

/** One session of a family as the app lists it, and what it kept in the store. */
export type Started = {
  /** The app's id, `local_<name>`. */
  host: string
  /** The app's id of the session that started it. */
  by: string
  title: string
  state?: string
  isLive?: boolean
  isArchived?: boolean
  /** What its main loop spent, then its agents' tokens and dollars; a status, if not `completed`. */
  usd: number
  /** `task`: the orchestrator task it ran for (T1...); `run`: the Workflow run it is an agent of (wf_1...). */
  agents: { tokens: number; usd: number; status?: string; task?: string; run?: string; parent?: number }[]
  /** Its task list: steps done of all. */
  steps?: [number, number]
}

/**
 * The owner's tree of 2026-12-16: seven sessions in four levels. The root is
 * this session (`local_root`, which the app does not list); under it a builder
 * and a reviewer; under the builder a parser and a lexer session, and under
 * the parser a test session; under the reviewer a docs session.
 */
export const ROOT = 'local_root'
export const OWNER: Started[] = [
  { host: 'local_build', by: ROOT, title: 'Build the compiler', state: 'working', isLive: true, usd: 2, agents: [{ tokens: 1_000, usd: 0.5 }, { tokens: 2_000, usd: 1 }], steps: [1, 3] },
  { host: 'local_review', by: ROOT, title: 'Review the compiler', state: 'idle', isLive: true, usd: 1, agents: [{ tokens: 500, usd: 0.25 }] },
  { host: 'local_parser', by: 'local_build', title: 'Write the parser', state: 'working', isLive: true, usd: 4, agents: [{ tokens: 4_000, usd: 2 }, { tokens: 1_500, usd: 0.75, status: 'running' }] },
  { host: 'local_lexer', by: 'local_build', title: 'Write the lexer', state: 'idle', isLive: false, usd: 0.5, agents: [{ tokens: 300, usd: 0.1 }] },
  { host: 'local_tests', by: 'local_parser', title: 'Test the parser', state: 'needs_input', isLive: true, usd: 3, agents: [{ tokens: 700, usd: 0.3 }] },
  { host: 'local_docs', by: 'local_review', title: 'Document the compiler', state: 'idle', isLive: false, isArchived: true, usd: 0.75, agents: [{ tokens: 250, usd: 0.05 }] },
]

/**
 * A session with the orchestrator's ledger (two tasks) and a Workflow run (two agents) of its own, under
 * the root: what a sub-session's rows can hold besides plain agents. Four agents in all.
 */
export const LEAD: Started[] = [
  {
    host: 'local_lead',
    by: ROOT,
    title: 'Lead the review',
    state: 'working',
    isLive: true,
    usd: 1,
    agents: [
      { tokens: 100, usd: 0.1, task: 'T1' },
      { tokens: 200, usd: 0.2, task: 'T2' },
      { tokens: 300, usd: 0.3, run: 'wf_9' },
      { tokens: 400, usd: 0.4, run: 'wf_9' },
    ],
  },
]

/**
 * Two sessions under the root that the other fixtures lack: one with an agent that delegates (A1 holds A2 and A3,
 * A4 stands alone), and one with 170 agents, more than the chart draws (160 members in all), so its ring ends in a "+N" arc.
 */
export const DELEGATING: Started = {
  host: 'local_deleg',
  by: ROOT,
  title: 'Delegate the work',
  state: 'working',
  isLive: true,
  usd: 1,
  agents: [{ tokens: 100, usd: 0.1 }, { tokens: 200, usd: 0.2, parent: 0 }, { tokens: 300, usd: 0.3, parent: 0 }, { tokens: 400, usd: 0.4 }],
}
export const CAPPED: Started = {
  host: 'local_capped',
  by: ROOT,
  title: 'Run the sweep',
  state: 'idle',
  isLive: true,
  usd: 2,
  agents: Array.from({ length: 170 }, () => ({ tokens: 10, usd: 0.01 })),
}

const spent = (usd: number, tokens: number) => ({ model: 'claude-opus-5-5', usd, byModel: { 'opus-5-5': { tokens, usd } } })

/** What a started session keeps in the store (keep.ts): rows under its own engine id, the app's id beside them. */
export const keptOf = (one: Started, savedAt = 900) => ({
  sessionId: `eng-${one.host}`,
  hostId: one.host,
  savedAt,
  agents: one.agents.map((agent, i) => ({
    id: `${one.host}-agent-${i + 1}`,
    type: 'Explore',
    description: `${one.title} part ${i + 1}`,
    status: agent.status ?? 'completed',
    startedAt: 100 + i,
    ...(agent.run === undefined ? {} : { runId: agent.run }),
    ...(agent.parent === undefined ? {} : { parentId: `${one.host}-agent-${agent.parent + 1}` }),
    ...(agent.status === undefined || agent.status === 'completed' ? { endedAt: 800 } : {}),
    calls: 2,
    tokens: agent.tokens,
    model: 'claude-opus-5-5',
    usd: agent.usd,
    byModel: { 'opus-5-5': { tokens: agent.tokens, usd: agent.usd } },
  })),
  tasks: one.steps === undefined ? [] : Array.from({ length: one.steps[1] }, (_, i) => ({ id: String(i + 1), text: `Step ${i + 1}`, status: (i < one.steps![0] ? 'completed' : 'pending') as 'completed' | 'pending' })),
  runs: [...new Set(one.agents.flatMap(agent => (agent.run === undefined ? [] : [agent.run])))].map(id => ({ id, name: 'review', ownerId: `eng-${one.host}`, startedAt: 100 })),
  // An agent that others name as their parent is a session of its own in the tree, which a tone marks.
  tones: Object.fromEntries(one.agents.flatMap(agent => (agent.parent === undefined ? [] : [[`agent:${one.host}-agent-${agent.parent + 1}`, 1] as const]))),
  background: [],
  main: spent(one.usd, 100),
  ...(one.agents.some(agent => agent.task !== undefined)
    ? {
        policy: 'balanced' as const,
        ledger: one.agents.flatMap((agent, i) =>
          agent.task === undefined
            ? []
            : [{ id: agent.task, role: 'builder' as const, objective: `Do ${agent.task}`, deps: [], status: 'completed' as const, requested: { model: 'sonnet', effort: 'medium' }, agentId: `${one.host}-agent-${i + 1}`, createdAt: 50, startedAt: 100, endedAt: 800 }],
        ),
      }
    : {}),
})

/** `list_sessions`' text for a family: a JSON array of the app's rows. */
export const listText = (family: readonly Started[]) =>
  JSON.stringify(
    family.map((one, i) => ({
      sessionId: one.host,
      title: one.title,
      ...(one.state === undefined ? {} : { state: one.state }),
      isRunning: one.state === 'working',
      live: one.isLive ?? false,
      isArchived: one.isArchived ?? false,
      startedBy: one.by,
      lastActivityAt: new Date(1_700_000_000_000 + i * 60_000).toISOString(),
    })),
  )

/** The store a family leaves: each session's rows under `agent-watch:rows:<engine id>`. */
export const familyStore = (family: readonly Started[]): Record<string, unknown> => Object.fromEntries(family.map(one => [`agent-watch:rows:eng-${one.host}`, keptOf(one)]))

/** The answer the app gives `list_sessions`: text, as MCP returns it. */
export const answered = (text: string) => ({ content: [{ type: 'text' as const, text }], isError: false })

/**
 * `populate`, in a session `local_root` that started the owner's tree: the app lists the
 * family (the kit's `mcp.call` hook), the store holds each one's rows, and the clock runs
 * past the first question.
 */
export const populateFamily = async ($: EngineInterface, on: On, family: readonly Started[] = OWNER) => {
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  mock.store(on, familyStore(family))
  on('ui.log', () => ({ value: undefined }))
  on('mcp.call', (_, e) => ({ value: e.tool === 'list_sessions' ? answered(listText(family)) : answered('') }) as never)
  const out = await populate($, on)
  await out.clock.advance(3_000)
  return out
}

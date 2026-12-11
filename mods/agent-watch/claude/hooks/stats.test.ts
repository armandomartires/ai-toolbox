import { expect, test } from 'claude-code/testing'

import type { AgentRow, OrchTask } from '../types'
import { PRICES_AS_OF } from './price'
import { agentsLine, costLine, durationText, modelMix, typeCost, typeStats } from './stats'

// The two lines `/agent-watch cost` prints for a task brief (S019.T023). The delivery
// dashboard reads them back, so these tests pin their exact shape.

const row = (id: string, status: string, more: Partial<AgentRow> = {}): AgentRow => ({ id, type: 'Explore', description: id, status, startedAt: 0, calls: 0, tokens: 0, ...more })
const task = (id: string, role: OrchTask['role'], status: OrchTask['status'], agentId: string, requested = 'sonnet'): OrchTask => ({
  id, role, objective: id, deps: [], status, requested: { model: requested, effort: 'medium' }, agentId, createdAt: 0,
})

test('the cost line: total est., total tokens, priced models largest first, unpriced tokens, the prices date', () => {
  const rows = [
    row('a', 'completed', { tokens: 1_000_000, byModel: { 'opus-5-5': { tokens: 1_000_000, usd: 2.9 } } }),
    row('b', 'completed', { tokens: 200_000, byModel: { 'sonnet-5-5': { tokens: 200_000, usd: 1.2 } } }),
    row('c', 'failed', { tokens: 40_000, byModel: { m1: { tokens: 40_000 } } }),
  ]
  expect(costLine(rows, undefined)).toBe(`**Cost**: $4.10 est. · 1.2M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 · 40k tok unpriced · list prices ${PRICES_AS_OF}`)
  // The main loop's turns add to the same model's figure and to the tokens; nothing unpriced, no unpriced part.
  const main = { usage: { input: 100_000, output: 0, cacheRead: 0, cacheWrite: 0, cacheWrite1h: 0 }, usd: 0.4, byModel: { 'opus-5-5': { tokens: 100_000, usd: 0.4 } } }
  expect(costLine(rows.slice(0, 2), main)).toBe(`**Cost**: $4.50 est. · 1.3M tok · opus-5-5 $3.30 · sonnet-5-5 $1.20 · list prices ${PRICES_AS_OF}`)
  expect(costLine([], undefined)).toBe(`**Cost**: $0.00 est. · 0 tok · list prices ${PRICES_AS_OF}`)
})

test('tokens with no model record (an agent counted before 0.14.0, or from the ledger alone) are unpriced, never $0', () => {
  // Seen live 2026-12-12: four reviewers that ran under 0.13 printed `$0.00 est. · 6.7M tok`.
  const rows = [row('old', 'completed', { tokens: 6_700_000 }), row('new', 'completed', { tokens: 200_000, byModel: { 'sonnet-5-5': { tokens: 200_000, usd: 1.2 } } })]
  expect(costLine(rows.slice(0, 1), undefined)).toBe(`**Cost**: $0.00 est. · 6.7M tok · 6.7M tok unpriced · list prices ${PRICES_AS_OF}`)
  expect(costLine(rows, undefined)).toBe(`**Cost**: $1.20 est. · 6.9M tok · sonnet-5-5 $1.20 · 6.7M tok unpriced · list prices ${PRICES_AS_OF}`)
})

test('the agents line: each type by cost, its runs, outcomes, tokens, cost, model mix and summed duration', () => {
  const rows = [
    row('w1', 'completed', { type: 'task-orchestrator:reviewer', tokens: 1_000_000, usd: 2, model: 'claude-sonnet-5-5', endedAt: 120_000 }),
    row('w2', 'completed', { type: 'task-orchestrator:reviewer', tokens: 230_000, usd: 0.4, model: 'claude-sonnet-5-5', endedAt: 106_000 }),
    row('w3', 'completed', { type: 'task-orchestrator:investigator', tokens: 243_000, usd: 0.49, model: 'claude-sonnet-5-5', endedAt: 130_000 }),
    row('e1', 'failed', { tokens: 1_200, model: 'm1', unpricedTurns: 1, endedAt: 5_000 }),
  ]
  const ledger = [task('T1', 'reviewer', 'completed', 'w1'), task('T2', 'reviewer', 'partial', 'w2'), task('T3', 'investigator', 'completed', 'w3')]
  expect(agentsLine(rows, ledger, 999_999)).toBe(
    '**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.2M tok · $2.40 · sonnet-5-5 · 3m46s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s; Explore 1 run · 1 failed · 1.2k tok · $— · m1 · 5s',
  )
  expect(agentsLine([], [], 0)).toBe('**Agents**: none')
})

test('a type is the ledger role joined by agent id, else the agent type without its plugin prefix; outcomes map the ledger words', () => {
  const rows = [
    row('w1', 'running', { type: 'task-orchestrator:builder' }),
    row('w2', 'completed', { type: 'general-purpose' }),
    row('w3', 'killed', { type: 'critic' }),
    row('w4', 'completed', { type: 'Explore' }),
  ]
  // w2 is a ledger worker spawned under a plain type: the ledger's role wins; its blocked counts partial.
  const types = typeStats(rows, [task('T9', 'tester', 'blocked', 'w2'), task('T8', 'debugger', 'cancelled', 'w4')], 1_000)
  expect(types.map(one => one.type).sort()).toEqual(['builder', 'critic', 'debugger', 'tester'])
  const of = (type: string) => types.find(one => one.type === type)!.outcomes
  expect(of('builder')).toMatchObject({ running: 1 })
  expect(of('tester')).toMatchObject({ partial: 1 })
  expect(of('critic')).toMatchObject({ stopped: 1 })
  expect(of('debugger')).toMatchObject({ stopped: 1 })
  // A running run's time counts up to now.
  expect(types.find(one => one.type === 'builder')!.durationMs).toBe(1_000)
})

test('model mix: one model bare, several with counts, the requested model when it differs', () => {
  expect(modelMix({ models: { 'sonnet-5-5': 2 }, requested: [] })).toBe('sonnet-5-5')
  expect(modelMix({ models: { 'sonnet-5-5': 2, 'opus-5-5': 1 }, requested: [] })).toBe('sonnet-5-5 ×2, opus-5-5 ×1')
  expect(modelMix({ models: {}, requested: [] })).toBe('—')
  const rows = [row('b1', 'completed', { type: 'x', model: 'claude-sonnet-5-5' }), row('b2', 'completed', { type: 'x', model: 'claude-opus-5-5' })]
  const [one] = typeStats(rows, [task('T1', 'builder', 'completed', 'b1', 'opus'), task('T2', 'builder', 'completed', 'b2', 'opus')], 0)
  expect(modelMix(one!)).toBe('opus-5-5 ×1, sonnet-5-5 ×1 (req opus-5-5)')
})

test('a type cost: priced, part unpriced with +, none priced $—; durations', () => {
  expect([typeCost({ usd: 2.4, priced: 2, unpriced: 0 }), typeCost({ usd: 2.4, priced: 1, unpriced: 1 }), typeCost({ usd: 0, priced: 0, unpriced: 1 })]).toEqual(['$2.40', '$2.40+', '$—'])
  expect([durationText(5_000), durationText(226_000), durationText(3_720_000)]).toEqual(['5s', '3m46s', '1h02m'])
})

test('a retried task groups its earlier attempt under its role, with the attempt\'s own outcome', () => {
  const retried: OrchTask = { ...task('T1', 'builder', 'completed', 'w2'), priorAgentIds: ['w1'] }
  const rows = [
    row('w1', 'failed', { type: 'general-purpose', tokens: 100, startedAt: 0, endedAt: 10_000 }),
    row('w2', 'completed', { type: 'general-purpose', tokens: 200, startedAt: 10_000, endedAt: 30_000 }),
  ]
  const [one, ...rest] = typeStats(rows, [retried], 60_000)
  expect(rest).toEqual([])
  expect(one).toMatchObject({ type: 'builder', runs: 2, tokens: 300, durationMs: 30_000, outcomes: { ok: 1, failed: 1, partial: 0, stopped: 0, running: 0 } })
})

test('a lower-bound model adds + to its amount and to the total', () => {
  const rows = [row('h', 'completed', { tokens: 150_000, byModel: { 'haiku-5-5': { tokens: 150_000, usd: 0.0065, isLowerBound: true } } })]
  expect(costLine(rows, undefined)).toBe(`**Cost**: $0.01+ est. · 150k tok · haiku-5-5 $0.01+ · list prices ${PRICES_AS_OF}`)
})

test('a type whose agents have no turn yet shows $—, as the table shows no cost', () => {
  expect(typeCost({ usd: 0, priced: 0, unpriced: 0 })).toBe('$—')
})

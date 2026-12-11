// Pure logic: no `$`, so a test calls it directly.
//
// What `/agent-watch cost` prints and the AGENT TYPES section draws
// (S019.T023): the session's cost by model, and its agents grouped by type.
// The two lines are a contract: the delivery dashboard reads them from a task
// brief, so their shape changes only together with the dashboard's reader.

import type { AgentRow, ByModel, MainSpent, OrchTask } from '../types'
import { PRICES_AS_OF, modelKey, splitTokens, usdText } from './price'
import { tokensText } from './sessions'

/** Every model's tokens and priced dollars, over the rows and the main loop. */
export const byModelOf = (rows: readonly AgentRow[], main: MainSpent | undefined): ByModel => {
  const out: ByModel = {}
  for (const one of [...rows.map(row => row.byModel), main?.byModel]) {
    for (const [key, spent] of Object.entries(one ?? {})) {
      const was = out[key]
      const usd = spent.usd === undefined ? was?.usd : (was?.usd ?? 0) + spent.usd
      const isLow = spent.isLowerBound === true || was?.isLowerBound === true
      out[key] = { tokens: (was?.tokens ?? 0) + spent.tokens, ...(usd === undefined ? {} : { usd }), ...(isLow ? { isLowerBound: true as const } : {}) }
    }
  }
  return out
}

/**
 * The brief's cost line: `**Cost**: $4.10 est. · 1.2M tok · opus-5-5 $2.90 ·
 * sonnet-5-5 $1.20 · list prices 2026-12-11`. Tokens are every row's and the
 * main loop's; the dollar list names priced models only, largest first; an
 * unpriced model's tokens, and those of a row with no model record, add `· N tok unpriced`. A model with a turn priced
 * as a lower bound (`isOverPromptTier`) ends in `+`, and so does the total.
 */
export const costLine = (rows: readonly AgentRow[], main: MainSpent | undefined): string => {
  const models = Object.entries(byModelOf(rows, main))
  const priced = models.filter(([, one]) => one.usd !== undefined).sort((a, b) => b[1].usd! - a[1].usd! || a[0].localeCompare(b[0]))
  const usd = priced.reduce((sum, [, one]) => sum + one.usd!, 0)
  const low = (one: { isLowerBound?: true }) => (one.isLowerBound === true ? '+' : '')
  const tokens = rows.reduce((sum, row) => sum + row.tokens, 0) + (main?.usage === undefined ? 0 : splitTokens(main.usage))
  // Unpriced is every token no priced model accounts for: an unpriced model's,
  // and a row's with no model record at all (counted before 0.14.0, or known
  // only from the ledger), which would otherwise read as $0.
  const unpriced = Math.max(0, tokens - priced.reduce((sum, [, one]) => sum + one.tokens, 0))
  const isLow = priced.some(([, one]) => one.isLowerBound === true)
  const parts = [`${usdText(usd)}${isLow ? '+' : ''} est.`, `${tokensText(tokens)} tok`, ...priced.map(([key, one]) => `${key} ${usdText(one.usd!)}${low(one)}`)]
  if (unpriced > 0) parts.push(`${tokensText(unpriced)} tok unpriced`)
  parts.push(`list prices ${PRICES_AS_OF}`)
  return `**Cost**: ${parts.join(' · ')}`
}

export type Outcome = 'ok' | 'partial' | 'failed' | 'stopped' | 'running'
const OUTCOMES: readonly Outcome[] = ['ok', 'partial', 'failed', 'stopped', 'running']

/** One agent type's figures: its runs, their outcomes, tokens, cost, observed and requested models, and summed duration. */
export type TypeStats = {
  type: string
  runs: number
  outcomes: Record<Outcome, number>
  tokens: number
  /** Dollars over its priced runs; `priced` and `unpriced` count runs. */
  usd: number
  priced: number
  unpriced: number
  /** Runs per observed model (`modelKey`). */
  models: Record<string, number>
  /** Requested models that differ from what was observed (ledger tasks only). */
  requested: string[]
  durationMs: number
}

/** A row's type: its ledger task's role when the orchestrator ran it, else its agent type without a plugin prefix (`task-orchestrator:builder` → `builder`). */
const typeOf = (row: AgentRow, task: OrchTask | undefined) => task?.role ?? (row.type.includes(':') ? row.type.slice(row.type.lastIndexOf(':') + 1) : row.type) ?? 'agent'

/** A run's outcome: the ledger's word for an orchestrated one (blocked counts partial, cancelled stopped), else its status. */
const outcomeOf = (row: AgentRow, task: OrchTask | undefined): Outcome => {
  const status = task?.status ?? row.status
  if (status === 'completed') return 'ok'
  if (status === 'partial' || status === 'blocked') return 'partial'
  if (status === 'failed') return 'failed'
  if (status === 'cancelled' || status === 'killed' || status === 'stopped') return 'stopped'
  return 'running'
}

/**
 * The session's agents grouped by type (task-orchestrator's role for its
 * workers, joined by agent id, an earlier attempt's by priorAgentIds; a plain
 * subagent's own type), ordered by cost,
 * then tokens, largest first. Only agents with a row count: a queued ledger
 * task has run nothing.
 */
export const typeStats = (rows: readonly AgentRow[], ledger: readonly OrchTask[], now: number): TypeStats[] => {
  // A retried task names its earlier attempts' agents in priorAgentIds: they group under its role, keeping their own outcome.
  const byAgent = new Map(ledger.filter(task => task.agentId !== undefined).map(task => [task.agentId!, task] as const))
  const byPrior = new Map(ledger.flatMap(task => (task.priorAgentIds ?? []).map(id => [id, task] as const)))
  const out = new Map<string, TypeStats>()
  for (const row of rows) {
    const task = byAgent.get(row.id)
    const prior = task === undefined ? byPrior.get(row.id) : undefined
    const type = typeOf(row, task ?? prior)
    const one = out.get(type) ?? { type, runs: 0, outcomes: { ok: 0, partial: 0, failed: 0, stopped: 0, running: 0 }, tokens: 0, usd: 0, priced: 0, unpriced: 0, models: {}, requested: [], durationMs: 0 }
    one.runs++
    one.outcomes[outcomeOf(row, task)]++
    one.tokens += row.tokens
    if (row.usd !== undefined) {
      one.usd += row.usd
      one.priced++
    }
    if ((row.unpricedTurns ?? 0) > 0) one.unpriced++
    const seen = row.model ?? task?.observed?.model
    if (seen !== undefined) one.models[modelKey(seen)] = (one.models[modelKey(seen)] ?? 0) + 1
    if (task !== undefined) {
      const asked = modelKey(task.requested.model)
      if ((seen === undefined || asked !== modelKey(seen)) && !one.requested.includes(asked)) one.requested.push(asked)
    }
    one.durationMs += Math.max(0, (row.endedAt ?? now) - row.startedAt)
    out.set(type, one)
  }
  return [...out.values()].sort((a, b) => b.usd - a.usd || b.tokens - a.tokens || a.type.localeCompare(b.type))
}

/** A duration as the brief writes it: `45s`, `3m46s`, `1h02m`. */
export const durationText = (ms: number) => {
  const s = Math.round(ms / 1000)
  if (s < 60) return `${s}s`
  if (s < 3600) return `${Math.floor(s / 60)}m${String(s % 60).padStart(2, '0')}s`
  return `${Math.floor(s / 3600)}h${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`
}

/** A type's models: `sonnet-5-5` when one, `sonnet-5-5 ×2, opus-5-5 ×1` when several, `—` when none; ` (req opus-5-5)` when the requested differs. */
export const modelMix = (one: Pick<TypeStats, 'models' | 'requested'>) => {
  const models = Object.entries(one.models).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
  const mix = models.length === 0 ? '—' : models.length === 1 ? models[0]![0] : models.map(([key, n]) => `${key} ×${n}`).join(', ')
  return one.requested.length === 0 ? mix : `${mix} (req ${one.requested.join(', ')})`
}

/** A type's cost: `$2.40`, `$2.40+` when some runs were unpriced, `$—` when none was priced (nor run a turn, as the table shows no cost). */
export const typeCost = (one: Pick<TypeStats, 'usd' | 'priced' | 'unpriced'>) =>
  one.priced === 0 ? '$—' : `${usdText(one.usd)}${one.unpriced > 0 ? '+' : ''}`

/** One type as an entry: `reviewer 2 runs · 1 ok 1 partial · 1.2M tok · $2.40 · sonnet-5-5 · 3m46s`. */
export const typeEntry = (one: TypeStats) => {
  const outcomes = OUTCOMES.filter(word => one.outcomes[word] > 0).map(word => `${one.outcomes[word]} ${word}`).join(' ')
  return [`${one.type} ${one.runs} run${one.runs === 1 ? '' : 's'}`, outcomes, `${tokensText(one.tokens)} tok`, typeCost(one), modelMix(one), durationText(one.durationMs)].join(' · ')
}

/** The brief's agents line: `**Agents**: ` and every type's entry, joined by `; `; `none` with no agent. */
export const agentsLine = (rows: readonly AgentRow[], ledger: readonly OrchTask[], now: number) => {
  const types = typeStats(rows, ledger, now)
  return `**Agents**: ${types.length === 0 ? 'none' : types.map(typeEntry).join('; ')}`
}

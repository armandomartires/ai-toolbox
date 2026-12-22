// Pure logic: no `$`, so a test calls it directly.
//
// Anthropic's list prices, dated, so an estimate never goes online
// (S019.T023): the mod does not fetch them, and parsing a docs page at run
// time is fragile. `scripts/check-model-prices.py` compares PRICES with the
// pricing page's model table and fails when they differ: run it by hand or
// on a schedule, then update this table and PRICES_AS_OF together.
//
// One line per row of the page's table, in its order, so the script can read
// the table back: `page` is the row's model name as the page writes it, with
// any parenthetical link dropped.

/** The day the prices below were read from PRICE_SOURCE. */
export const PRICES_AS_OF = '2026-12-22'
/** Where the prices come from: the model pricing table. */
export const PRICE_SOURCE = 'https://platform.claude.com/docs/en/about-claude/pricing.md'

/** US dollars per million tokens: base input, 5-minute and 1-hour cache writes, cache reads, output. */
export type Price = { id: string; page: string; input: number; write5m: number; write1h: number; read: number; output: number; isLongPrompt?: true }

export const PRICES: readonly Price[] = [
  { id: 'claude-fable-5-2', page: 'Claude Fable 5.2', input: 8, write5m: 10, write1h: 16, read: 0.2, output: 40 },
  { id: 'claude-mythos-5-2', page: 'Claude Mythos 5.2', input: 8, write5m: 10, write1h: 16, read: 0.2, output: 40 },
  { id: 'claude-fable-5-1', page: 'Claude Fable 5.1', input: 10, write5m: 12.5, write1h: 20, read: 0.25, output: 50 },
  { id: 'claude-mythos-5-1', page: 'Claude Mythos 5.1', input: 10, write5m: 12.5, write1h: 20, read: 0.25, output: 50 },
  { id: 'claude-fable-5', page: 'Claude Fable 5', input: 10, write5m: 12.5, write1h: 20, read: 1, output: 50 },
  { id: 'claude-mythos-5', page: 'Claude Mythos 5', input: 10, write5m: 12.5, write1h: 20, read: 1, output: 50 },
  { id: 'claude-opus-5-6', page: 'Claude Opus 5.6', input: 4, write5m: 5, write1h: 8, read: 0.2, output: 20 },
  { id: 'claude-opus-5-5', page: 'Claude Opus 5.5', input: 4, write5m: 5, write1h: 8, read: 0.2, output: 20 },
  { id: 'claude-opus-5', page: 'Claude Opus 5', input: 5, write5m: 6.25, write1h: 10, read: 0.5, output: 25 },
  { id: 'claude-opus-4-8', page: 'Claude Opus 4.8', input: 5, write5m: 6.25, write1h: 10, read: 0.5, output: 25 },
  { id: 'claude-opus-4-7', page: 'Claude Opus 4.7', input: 5, write5m: 6.25, write1h: 10, read: 0.5, output: 25 },
  { id: 'claude-opus-4-6', page: 'Claude Opus 4.6', input: 5, write5m: 6.25, write1h: 10, read: 0.5, output: 25 },
  { id: 'claude-opus-4-5', page: 'Claude Opus 4.5', input: 5, write5m: 6.25, write1h: 10, read: 0.5, output: 25 },
  { id: 'claude-opus-4-1', page: 'Claude Opus 4.1', input: 15, write5m: 18.75, write1h: 30, read: 1.5, output: 75 },
  { id: 'claude-opus-4', page: 'Claude Opus 4', input: 15, write5m: 18.75, write1h: 30, read: 1.5, output: 75 },
  { id: 'claude-sonnet-5-6', page: 'Claude Sonnet 5.6', input: 2, write5m: 2.5, write1h: 4, read: 0.1, output: 10 },
  { id: 'claude-sonnet-5-5', page: 'Claude Sonnet 5.5', input: 2, write5m: 2.5, write1h: 4, read: 0.1, output: 10 },
  { id: 'claude-sonnet-5', page: 'Claude Sonnet 5', input: 2, write5m: 2.5, write1h: 4, read: 0.2, output: 10 },
  { id: 'claude-sonnet-4-6', page: 'Claude Sonnet 4.6', input: 3, write5m: 3.75, write1h: 6, read: 0.3, output: 15 },
  { id: 'claude-sonnet-4-5', page: 'Claude Sonnet 4.5', input: 3, write5m: 3.75, write1h: 6, read: 0.3, output: 15 },
  { id: 'claude-sonnet-4', page: 'Claude Sonnet 4', input: 3, write5m: 3.75, write1h: 6, read: 0.3, output: 15 },
  { id: 'claude-haiku-5-5', page: 'Claude Haiku 5.5 (for prompts up to 100,000 tokens)', input: 0.1, write5m: 0.125, write1h: 0.2, read: 0.01, output: 0.5 },
  { id: 'claude-haiku-5-5', page: 'Claude Haiku 5.5 (for prompts over 100,000 tokens)', input: 0.5, write5m: 0.625, write1h: 1, read: 0.05, output: 2.5, isLongPrompt: true },
  { id: 'claude-haiku-4-5', page: 'Claude Haiku 4.5', input: 1, write5m: 1.25, write1h: 2, read: 0.1, output: 5 },
]

/** A bare family name resolves to its newest model in PRICES. */
const ALIASES: ReadonlyMap<string, string> = new Map(Object.entries({
  opus: 'claude-opus-5-6',
  sonnet: 'claude-sonnet-5-6',
  haiku: 'claude-haiku-5-5',
  fable: 'claude-fable-5-2',
  mythos: 'claude-mythos-5-2',
}))

/** Turn usage split the way it is priced: the four counts, with the cache write split by lifetime when the engine reported it. */
export type UsageSplit = {
  input: number
  output: number
  cacheRead: number
  /** Every cache write, both lifetimes. */
  cacheWrite: number
  /** The part of `cacheWrite` written for one hour; the rest is priced at the 5-minute rate. */
  cacheWrite1h: number
}

export const NO_USAGE: UsageSplit = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cacheWrite1h: 0 }

/** The engine's `TurnUsage`, the fields read here. */
export type TurnUsageLike = {
  input_tokens?: number
  output_tokens?: number
  cache_read_input_tokens?: number
  cache_creation_input_tokens?: number
  ephemeral_5m_input_tokens?: number
  ephemeral_1h_input_tokens?: number
}

const count = (n: unknown) => (typeof n === 'number' && Number.isFinite(n) && n > 0 ? n : 0)

/**
 * A turn's usage as a split. A write with no lifetime split counts as
 * 5-minute, as `/cost` prices it; a usage that reports only the split is
 * taken at the split's sum, never as no write.
 */
export const splitOf = (usage: TurnUsageLike): UsageSplit => {
  const cacheWrite = Math.max(count(usage.cache_creation_input_tokens), count(usage.ephemeral_5m_input_tokens) + count(usage.ephemeral_1h_input_tokens))
  return {
    input: count(usage.input_tokens),
    output: count(usage.output_tokens),
    cacheRead: count(usage.cache_read_input_tokens),
    cacheWrite,
    cacheWrite1h: Math.min(cacheWrite, count(usage.ephemeral_1h_input_tokens)),
  }
}

export const addSplit = (a: UsageSplit, b: UsageSplit): UsageSplit => ({
  input: a.input + b.input,
  output: a.output + b.output,
  cacheRead: a.cacheRead + b.cacheRead,
  cacheWrite: a.cacheWrite + b.cacheWrite,
  cacheWrite1h: a.cacheWrite1h + b.cacheWrite1h,
})

/**
 * A model id as PRICES keys it: a provider prefix (`us.anthropic.`,
 * `anthropic/`), a context tag (`[1m]`), a version or date suffix
 * (`-20250514`, `-v1:0`, `@20250514`, `-latest`) dropped; a bare family
 * name resolved to its newest model. Undefined for no id.
 */
export const normalizeModel = (model: string | undefined): string | undefined => {
  if (model === undefined) return undefined
  let id = model.trim().toLowerCase()
  if (id === '') return undefined
  id = id.replace(/\[[^\]]*\]$/, '')
  const alias = ALIASES.get(id)
  if (alias !== undefined) return alias
  const at = id.lastIndexOf('claude-')
  if (at > 0) id = id.slice(at)
  id = id
    .replace(/@.*$/, '')
    .replace(/-v\d+(:\d+)?$/, '')
    .replace(/-latest$/, '')
    .replace(/-\d{8}$/, '')
    .replace(/-0$/, '')
  return id
}

/** A model's id as `/agent-watch cost` writes it: the table's id without `claude-` (`opus-5-5`), else the id as given; `unknown` for none. */
export const modelKey = (model: string | undefined): string => {
  const id = normalizeModel(model)
  return id === undefined ? 'unknown' : id.replace(/^claude-/, '')
}

/** A split's tokens, the four counts summed. */
export const splitTokens = (split: UsageSplit) => split.input + split.output + split.cacheRead + split.cacheWrite

/** The table's row for a model, its ≤ 100K-prompt row where it has two; none for a model it does not list. */
export const priceOf = (model: string | undefined): Price | undefined => {
  const id = normalizeModel(model)
  return id === undefined ? undefined : PRICES.find(one => one.id === id && one.isLongPrompt === undefined)
}

/** The prompt size past which a model with a long-prompt row charges that row's rates. */
export const LONG_PROMPT = 100_000

/**
 * Whether a turn on `model` may have charged its long-prompt rates: the model
 * has such a row and the turn's prompt (input, cache reads, cache writes)
 * passed LONG_PROMPT. A turn sums its responses, so the threshold, which is
 * per request, cannot be read from it: such a turn is priced at the lower
 * rates by `costOf` and counted as a lower bound, `+`, by its readers.
 */
export const isOverPromptTier = (model: string | undefined, split: UsageSplit): boolean => {
  const id = normalizeModel(model)
  return id !== undefined && PRICES.some(one => one.id === id && one.isLongPrompt === true) && split.input + split.cacheRead + split.cacheWrite > LONG_PROMPT
}

/**
 * What `split` costs on `model` at list prices, in US dollars; undefined
 * when the table does not price the model. A model with a long-prompt row
 * goes at its <= 100K rates: past 100K that is a lower bound
 * (`isOverPromptTier`). Fast mode, US-only inference and server-tool fees
 * are not counted.
 */
export const costOf = (model: string | undefined, split: UsageSplit): number | undefined => {
  const price = priceOf(model)
  if (price === undefined) return undefined
  const write5m = Math.max(0, split.cacheWrite - split.cacheWrite1h)
  return (
    (split.input * price.input +
      split.output * price.output +
      split.cacheRead * price.read +
      write5m * price.write5m +
      split.cacheWrite1h * price.write1h) /
    1_000_000
  )
}

const FAMILY: ReadonlyMap<string, string> = new Map(Object.entries({ opus: 'opus', sonnet: 'son', haiku: 'haiku', fable: 'fable', mythos: 'myth' }))

/** A model's short name for a narrow column: `opus5.5`, `son5.5`, `haiku4.5`; an id it cannot read, cut to `width`. */
export const shortModel = (model: string | undefined, width = 8): string => {
  if (model === undefined || model === '') return ''
  const id = normalizeModel(model) ?? model
  const parts = /^claude-([a-z]+)-(\d+)(?:-(\d+))?$/.exec(id)
  const family = parts === null ? undefined : FAMILY.get(parts[1]!)
  const text = parts !== null && family !== undefined ? `${family}${parts[2]}${parts[3] === undefined ? '' : `.${parts[3]}`}` : id.replace(/^claude-/, '')
  return text.length <= width ? text : `${text.slice(0, Math.max(1, width - 1))}…`
}

/** Dollars as the pane writes them: `$1.23`, `$123`, `$1.2k`; a cost under a cent `<$0.01`; none `$0.00`. */
export const usdText = (usd: number): string => {
  if (usd <= 0) return '$0.00'
  if (usd < 0.005) return '<$0.01'
  // Each form takes the amount it rounds to, so 99.996 is `$100`, not `$100.00`.
  if (usd < 99.995) return `$${usd.toFixed(2)}`
  if (usd < 999.5) return `$${Math.round(usd)}`
  return `$${(usd / 1000).toFixed(1)}k`
}

/** What a roll-up spent: dollars over its priced rows, how many rows were priced, and how many had a turn the table could not price. */
export type Spend = { usd: number; priced: number; unpriced: number }

export const NO_SPEND: Spend = { usd: 0, priced: 0, unpriced: 0 }

/**
 * A loop's spend as a roll-up counts it: priced once a turn was, unpriced once
 * a turn was not, or once it holds tokens its model record does not account
 * for (an agent counted before 0.14.0, or known only from the ledger).
 */
export const spendOf = (held: { usd?: number; unpricedTurns?: number; tokens?: number; byModel?: Readonly<Record<string, { tokens: number }>> } | undefined): Spend => {
  const recorded = Object.values(held?.byModel ?? {}).reduce((sum, one) => sum + one.tokens, 0)
  return {
    usd: held?.usd ?? 0,
    priced: held?.usd === undefined ? 0 : 1,
    unpriced: (held?.unpricedTurns ?? 0) > 0 || (held?.tokens ?? 0) > recorded ? 1 : 0,
  }
}

export const addSpend = (a: Spend, b: Spend): Spend => ({ usd: a.usd + b.usd, priced: a.priced + b.priced, unpriced: a.unpriced + b.unpriced })

/**
 * A spend as a cell: blank when nothing was spent yet, `—` when nothing
 * spent could be priced (never `$0`), the priced sum with `+` ("at least")
 * when part of it could not.
 */
export const spendText = (spend: Spend): string =>
  spend.priced === 0 ? (spend.unpriced > 0 ? '—' : '') : `${usdText(spend.usd)}${spend.unpriced > 0 ? '+' : ''}`

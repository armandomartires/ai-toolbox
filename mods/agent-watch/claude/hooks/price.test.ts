import { expect, test } from 'claude-code/testing'

import { NO_USAGE, PRICES, PRICES_AS_OF, PRICE_SOURCE, costOf, isOverPromptTier, normalizeModel, priceOf, shortModel, spendText, splitOf, usdText } from './price'

// The price table and what reads it (S019.T023): list prices on a date, never fetched.

const M = 1_000_000
/** Dollars equal to a billionth: the kit has no toBeCloseTo. */
const near = (a: number | undefined, b: number) => expect(Math.abs((a ?? NaN) - b) < 1e-9).toBe(true)

test('the table is dated, names its source, and every row has the five prices', () => {
  expect(PRICES_AS_OF).toMatch(/^\d{4}-\d{2}-\d{2}$/)
  expect(PRICE_SOURCE).toBe('https://platform.claude.com/docs/en/about-claude/pricing.md')
  for (const one of PRICES) for (const key of ['input', 'write5m', 'write1h', 'read', 'output'] as const) expect(one[key]).toBeGreaterThan(0)
})

test('costOf prices each part of a split at its rate: input, output, cache reads, 5-minute and 1-hour writes', () => {
  const one = (part: Partial<typeof NO_USAGE>) => ({ ...NO_USAGE, ...part })
  // claude-opus-5-5: $4 in, $20 out, $0.20 read, $5 per 5m write, $8 per 1h write.
  near(costOf('claude-opus-5-5', one({ input: M })), 4)
  near(costOf('claude-opus-5-5', one({ output: M })), 20)
  near(costOf('claude-opus-5-5', one({ cacheRead: M })), 0.2)
  near(costOf('claude-opus-5-5', one({ cacheWrite: M })), 5)
  near(costOf('claude-opus-5-5', one({ cacheWrite: M, cacheWrite1h: M })), 8)
  near(costOf('claude-opus-5-5', one({ cacheWrite: 2 * M, cacheWrite1h: M })), 13)
  // The other models the coordinator listed, each priced from its own row.
  near(costOf('claude-sonnet-5-5', one({ input: M, output: M, cacheRead: M })), 2 + 10 + 0.1)
  near(costOf('claude-haiku-5-5', one({ input: M, output: M, cacheRead: M })), 0.1 + 0.5 + 0.01)
  near(costOf('claude-fable-5-2', one({ input: M, output: M, cacheRead: M })), 8 + 40 + 0.2)
  near(costOf('claude-opus-5', one({ input: M, output: M, cacheRead: M })), 5 + 25 + 0.5)
  // The 5.6 models, every rate: input, output, read, a 5m write and a 1h write.
  near(costOf('claude-opus-5-6', one({ input: M, output: M, cacheRead: M, cacheWrite: 2 * M, cacheWrite1h: M })), 4 + 20 + 0.2 + 5 + 8)
  near(costOf('claude-sonnet-5-6', one({ input: M, output: M, cacheRead: M, cacheWrite: 2 * M, cacheWrite1h: M })), 2 + 10 + 0.1 + 2.5 + 4)
  near(costOf('claude-sonnet-5', one({ input: M, output: M, cacheRead: M })), 2 + 10 + 0.2)
  // Nothing spent costs nothing on a known model.
  expect(costOf('claude-opus-5-5', NO_USAGE)).toBe(0)
})

test('costOf of a model the table does not know is undefined, never 0', () => {
  expect(costOf('gpt-6.2-sol', { ...NO_USAGE, input: M })).toBeUndefined()
  expect(costOf('m1', NO_USAGE)).toBeUndefined()
  expect(costOf(undefined, { ...NO_USAGE, input: M })).toBeUndefined()
  expect(costOf('', NO_USAGE)).toBeUndefined()
})

test('Haiku 5.5 goes at its ≤ 100K-prompt row; its long-prompt row is in the table, never chosen', () => {
  expect(priceOf('claude-haiku-5-5')?.input).toBe(0.1)
  expect(PRICES.filter(one => one.id === 'claude-haiku-5-5').map(one => one.input)).toEqual([0.1, 0.5])
})

test('the normaliser reads full ids, aliases, dates, provider prefixes and context tags', () => {
  expect(normalizeModel('claude-opus-5-5')).toBe('claude-opus-5-5')
  expect(normalizeModel('claude-opus-5-6')).toBe('claude-opus-5-6')
  expect(normalizeModel('opus')).toBe('claude-opus-5-6')
  expect(normalizeModel('Sonnet')).toBe('claude-sonnet-5-6')
  expect(normalizeModel('haiku')).toBe('claude-haiku-5-5')
  expect(normalizeModel('fable')).toBe('claude-fable-5-2')
  expect(normalizeModel('claude-opus-5-5[1m]')).toBe('claude-opus-5-5')
  expect(normalizeModel('claude-opus-4-20250514')).toBe('claude-opus-4')
  expect(normalizeModel('claude-opus-4-1-20250805')).toBe('claude-opus-4-1')
  expect(normalizeModel('claude-opus-4-0')).toBe('claude-opus-4')
  expect(normalizeModel('us.anthropic.claude-sonnet-4-5-20250929-v1:0')).toBe('claude-sonnet-4-5')
  expect(normalizeModel('anthropic/claude-haiku-4-5')).toBe('claude-haiku-4-5')
  expect(normalizeModel('claude-sonnet-4-6@20260101')).toBe('claude-sonnet-4-6')
  expect(normalizeModel('claude-sonnet-5-5-latest')).toBe('claude-sonnet-5-5')
  expect(normalizeModel(undefined)).toBeUndefined()
  expect(normalizeModel('  ')).toBeUndefined()
  // Each of those is priced.
  for (const id of ['opus', 'claude-opus-4-20250514', 'us.anthropic.claude-sonnet-4-5-20250929-v1:0', 'claude-opus-5-5[1m]']) expect(priceOf(id)).toBeDefined()
})

test('a short model name for the narrow column', () => {
  expect(shortModel('claude-opus-5-6')).toBe('opus5.6')
  expect(shortModel('claude-sonnet-5-6')).toBe('son5.6')
  expect(shortModel('claude-opus-5-5')).toBe('opus5.5')
  expect(shortModel('claude-sonnet-5-5')).toBe('son5.5')
  expect(shortModel('haiku')).toBe('haiku5.5')
  expect(shortModel('claude-fable-5-2')).toBe('fable5.2')
  expect(shortModel('claude-opus-4-20250514')).toBe('opus4')
  expect(shortModel('claude-mythos-5-1')).toBe('myth5.1')
  expect(shortModel('gpt-6.2-sol')).toBe('gpt-6.2…')
  expect(shortModel(undefined)).toBe('')
})

test('a turn usage becomes a split; a write with no lifetime split is 5-minute', () => {
  expect(splitOf({ input_tokens: 1, output_tokens: 2, cache_read_input_tokens: 3, cache_creation_input_tokens: 10, ephemeral_5m_input_tokens: 4, ephemeral_1h_input_tokens: 6 }))
    .toEqual({ input: 1, output: 2, cacheRead: 3, cacheWrite: 10, cacheWrite1h: 6 })
  expect(splitOf({ cache_creation_input_tokens: 10 })).toEqual({ ...NO_USAGE, cacheWrite: 10 })
  // The whole is never less than its parts, so a 1-hour part never exceeds it.
  expect(splitOf({ cache_creation_input_tokens: 5, ephemeral_1h_input_tokens: 9 })).toMatchObject({ cacheWrite: 9, cacheWrite1h: 9 })
})

test('dollars and spends as the pane writes them: unpriced is —, never $0; part unpriced is at least, with +', () => {
  expect([usdText(0), usdText(0.001), usdText(1.234), usdText(12.5), usdText(123.4), usdText(1234)]).toEqual(['$0.00', '<$0.01', '$1.23', '$12.50', '$123', '$1.2k'])
  expect(spendText({ usd: 0, priced: 0, unpriced: 0 })).toBe('')
  expect(spendText({ usd: 0, priced: 0, unpriced: 2 })).toBe('—')
  expect(spendText({ usd: 1.234, priced: 1, unpriced: 0 })).toBe('$1.23')
  expect(spendText({ usd: 1.234, priced: 1, unpriced: 1 })).toBe('$1.23+')
  expect(spendText({ usd: 0, priced: 1, unpriced: 0 })).toBe('$0.00')
})

test('a Haiku 5.5 turn whose prompt passes 100K is priced at the ≤ 100K rates and marked a lower bound', () => {
  // A turn sums its responses, so a 150K prompt may be two 75K requests: the low rate is a floor, never exact.
  const long = { ...NO_USAGE, input: 60_000, cacheRead: 50_000, output: 1_000 }
  expect(isOverPromptTier('claude-haiku-5-5', long)).toBe(true)
  near(costOf('claude-haiku-5-5', long), (60_000 * 0.1 + 50_000 * 0.01 + 1_000 * 0.5) / M)
  expect(isOverPromptTier('claude-haiku-5-5', { ...long, cacheRead: 40_000 })).toBe(false)
  // Only a model with a long-prompt row has a tier to pass.
  expect(isOverPromptTier('claude-opus-5-5', long)).toBe(false)
  expect(isOverPromptTier('m1', long)).toBe(false)
})

test('a usage that reports only the lifetime split is priced by it, not as no write', () => {
  const split = splitOf({ input_tokens: 0, output_tokens: 0, ephemeral_5m_input_tokens: 1_000, ephemeral_1h_input_tokens: 2_000 })
  expect(split.cacheWrite).toBe(3_000)
  expect(split.cacheWrite1h).toBe(2_000)
  expect(splitOf({ cache_creation_input_tokens: 5_000, ephemeral_1h_input_tokens: 2_000 }).cacheWrite).toBe(5_000)
})

test('dollars round into the next form: $100, then $1.0k', () => {
  expect(usdText(99.994)).toBe('$99.99')
  expect(usdText(99.996)).toBe('$100')
  expect(usdText(999.4)).toBe('$999')
  expect(usdText(999.6)).toBe('$1.0k')
})

test("an id named like an object's own key is not a family or an alias", () => {
  expect(normalizeModel('constructor')).toBe('constructor')
  expect(shortModel('claude-constructor-5')).toBe('constru…')
  expect(costOf('toString', NO_USAGE)).toBeUndefined()
})

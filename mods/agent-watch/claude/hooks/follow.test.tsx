import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, AgentSpawnInput, EngineInterface, On } from 'claude-code'

import { OWNER, ROOT, TREE, answered, engine, familyStore, keptOf, listText } from '../preview/fixtures'
import type { Started } from '../preview/fixtures'
import { HUNG_MS, STALL_MS, heldText, hold, IDLE_MS, LIVE_MS, REREAD_MS, START_DELAY_MS, TICK_MS } from './follow'
import { descendantsOf, joinRows, parseSessions } from './family'
import { RENEW_MS } from './keep'
import { tokensText } from './sessions'

// ADR-0076: the sessions this session started, followed from the clock. The app's
// answer is the test's `mcp.call` hook; the store is the kit's, or a versioned one below.

const PANE = { plugin: 'agent-watch', component: 'Pane', requestId: 'agent-watch', surface: 'terminal', props: { title: 'Agents', isFocused: false, bodyColumns: 100, placement: 'dock', scroll: { offset: 0, bodyRows: 90 }, view: {} } } as const

const names = async ($: EngineInterface) => {
  const ui = await $.ui.mount(PANE as never)
  const out = (await ui.findAll({ type: 'Text' })).map(one => one.text ?? '')
  await ui.unmount()
  return out
}
const hasSession = async ($: EngineInterface, title: string) => (await names($)).includes(title)

/** The app, as a hook: `answers` gives each call's answer (or never settles it), and every call is counted. */
const app = (on: On, answers: (call: number) => Promise<unknown> | unknown) => {
  const seen = { calls: 0, open: 0, mostOpen: 0, args: [] as unknown[] }
  on('mcp.call', async (_, e) => {
    seen.calls++
    seen.open++
    seen.mostOpen = Math.max(seen.mostOpen, seen.open)
    seen.args.push([e.server, e.tool, e.args])
    try {
      return { value: (await answers(seen.calls)) as never }
    } finally {
      seen.open--
    }
  })
  return seen
}
/** A store that versions each key as the engine's does: a write with a stale `ifVersion` is refused (`isSet: false`). */
const versioned = (on: On, entries: Record<string, unknown>) => {
  const held = new Map<string, { value: unknown; version: number }>(Object.entries(entries).map(([key, value]) => [key, { value: JSON.parse(JSON.stringify(value)), version: 1 }]))
  // `gets` lists every read; `keys` counts the key listings; `mostGets` is the most reads open at once.
  const hooks = { beforeVersionedAnswer: undefined as undefined | ((key: string) => void), refused: 0, gets: [] as string[], keys: 0, mostGets: 0, open: 0, before: undefined as undefined | (() => Promise<void>), empty: undefined as undefined | ((key: string) => boolean) }
  on('store.get', async (_, e) => {
    hooks.gets.push(e.key)
    hooks.mostGets = Math.max(hooks.mostGets, ++hooks.open)
    // A turn of the event loop, so reads asked together are open together.
    await Promise.resolve()
    await Promise.resolve()
    await hooks.before?.()
    hooks.open--
    const one = held.get(e.key)
    // A read that gives nothing (it failed, or the key was deleted and written again just then).
    if (hooks.empty?.(e.key) === true) return { value: undefined, version: 0 } as never
    const answer = { value: one?.value, version: one?.version ?? 0 }
    if (e.isVersioned) hooks.beforeVersionedAnswer?.(e.key)
    return answer as never
  })
  on('store.set', (_, e) => {
    const one = held.get(e.key)
    if (e.ifVersion !== undefined && e.ifVersion !== (one?.version ?? 0)) {
      hooks.refused++
      return { value: { isSet: false, version: one?.version ?? 0 } } as never
    }
    const version = (one?.version ?? 0) + 1
    held.set(e.key, { value: JSON.parse(JSON.stringify(e.value)), version })
    return { value: { isSet: true, version } } as never
  })
  on('store.keys', () => {
    hooks.keys++
    return { value: [...held.keys()] }
  })
  on('store.delete', (_, e) => {
    held.delete(e.key)
    return { value: undefined }
  })
  return { held, hooks }
}

/** The rows read from the store with the family's own prefix, in the order asked. */
const rowGets = (hooks: { gets: string[] }) => hooks.gets.filter(key => key.startsWith('agent-watch:rows:'))

const start = async ($: EngineInterface, on: On, options: { tool?: (call: Record<string, unknown>) => unknown } = {}) => {
  const clock = mock.clock(on, { now: 10_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  const store = versioned(on, familyStore(OWNER))
  on('ui.log', () => ({ value: undefined }))
  const listed = { value: [] as AgentInfo[] }
  const said = engine(on, listed, options.tool)
  return { clock, said, listed, ...store }
}

test("session.start does not wait for the app: it returns while the question is still unasked, and no sub-session is drawn until the answer", async ($, on) => {
  const { clock } = await start($, on)
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  expect(seen.calls).toBe(0)
  expect(await hasSession($, 'Build the compiler')).toBe(false)
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  expect(seen.args[0]).toEqual(['ccd_session_mgmt', 'list_sessions', { linked: true, include_archived: true, limit: 100 }])
  expect(await hasSession($, 'Build the compiler')).toBe(true)
  expect(await hasSession($, 'Test the parser')).toBe(true)
})

test('a hung call neither stalls session.start nor the beats for ever: one question is open, and after HUNG_MS it is let go and the next waits for an ordinary slot, dropping the late answer', async ($, on) => {
  const { clock } = await start($, on)
  const seen = app(on, async call => {
    // The first call never answers in time; the second is quick; the first's answer, when it comes, lists a different family.
    if (call === 1) {
      await clock.sleep(HUNG_MS + 8_000)
      return answered(listText([{ host: 'local_late', by: ROOT, title: 'Late arrival', usd: 0, agents: [] }]))
    }
    return answered(listText(OWNER))
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + TICK_MS * 4)
  // Beats came and went: still the one question, still nothing drawn.
  expect(seen.calls).toBe(1)
  expect(seen.mostOpen).toBe(1)
  expect(await hasSession($, 'Build the compiler')).toBe(false)
  // HUNG_MS on the question is let go, but it is not asked again at once: the next ordinary slot is LIVE_MS later.
  await clock.advance(HUNG_MS + TICK_MS * 2)
  expect(seen.calls).toBe(1)
  // The first answer arrives at last: it changes nothing.
  await clock.advance(10_000)
  expect(await hasSession($, 'Late arrival')).toBe(false)
  expect(seen.calls).toBe(1)
  await clock.advance(LIVE_MS - 10_000 - TICK_MS * 2)
  expect(seen.calls).toBe(2)
  expect(await hasSession($, 'Build the compiler')).toBe(true)
  expect(await hasSession($, 'Late arrival')).toBe(false)
})

test("HUNG_MS is the app's call alone: store reads that take longer than it after a quick answer are not let go, and their rows are drawn", async ($, on) => {
  const { clock, hooks } = await start($, on)
  const seen = app(on, () => answered(listText(OWNER)))
  // Each row read takes HUNG_MS and more; they run together, so the beat takes about that.
  hooks.before = () => clock.sleep(HUNG_MS + 5_000)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + HUNG_MS)
  // Past HUNG_MS from the beat's start, the question was answered long ago: the beat is still its own, no second question.
  expect(seen.calls).toBe(1)
  expect(await hasSession($, 'Build the compiler')).toBe(false)
  await clock.advance(6_000)
  expect(await hasSession($, 'Build the compiler')).toBe(true)
  expect(seen.calls).toBe(1)
})

test("a read that gives nothing for a key already known keeps its figures and is read again next time: they never leave the atom", async ($, on) => {
  const { clock, hooks } = await start($, on)
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  const costs = async () => (await names($)).filter(text => text.includes('$'))
  const whole = await costs()
  expect(whole).toContain('$16.20')
  // The parser's key reads empty once (at the re-read), then well: the total never drops by the parser's $6.75, here or after.
  let empties = 0
  hooks.empty = key => key === 'agent-watch:rows:eng-local_parser' && ++empties === 1
  hooks.gets.length = 0
  await clock.advance(REREAD_MS * 2)
  expect(empties).toBe(1)
  expect(await costs()).toEqual(whole)
  await clock.advance(REREAD_MS * 2)
  expect(rowGets(hooks).filter(key => key.endsWith('local_parser')).length).toBeGreaterThanOrEqual(2)
  expect(await costs()).toEqual(whole)
  expect(seen.calls).toBe(1)
  // And when the app's question is asked again, a failed read of a key holds the figures too.
  empties = 0
  hooks.empty = key => key === 'agent-watch:rows:eng-local_parser' && ++empties === 1
  await clock.advance(LIVE_MS)
  expect(seen.calls).toBe(2)
  expect(await costs()).toEqual(whole)
})

test('a question asked for while a call is let go waits for the slot, not the next beat; and a beat stuck in the store reads is let go after STALL_MS', async ($, on) => {
  const { clock, hooks } = await start($, on)
  const seen = app(on, async call => {
    if (call === 1) await clock.sleep(HUNG_MS + 8_000)
    return answered(listText(OWNER))
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + HUNG_MS - TICK_MS)
  // The person's turn ends while the call hangs: that asks for a question.
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 'a', usage: undefined } as never)
  await clock.advance(TICK_MS * 3)
  // The call is let go: the question wanted waits for the slot, LIVE_MS after the let-go, and the next beats do not ask.
  await clock.advance(TICK_MS * 4)
  expect(seen.calls).toBe(1)
  await clock.advance(LIVE_MS - TICK_MS * 4)
  expect(seen.calls).toBe(2)
  expect(await hasSession($, 'Build the compiler')).toBe(true)
  // A beat stuck in the store reads, after a quick answer, is let go after STALL_MS (the call itself is long answered): the next question is asked a slot later.
  hooks.before = () => clock.sleep(30 * 60_000)
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 'b', usage: undefined } as never)
  await clock.advance(TICK_MS * 2)
  expect(seen.calls).toBe(3)
  hooks.before = undefined
  await clock.advance(STALL_MS - TICK_MS * 4)
  expect(seen.calls).toBe(3)
  await clock.advance(TICK_MS * 4 + LIVE_MS)
  expect(seen.calls).toBe(4)
})

test('a beat let go while it reads the held family is dropped when it wakes: it asks nothing, even with a question wanted by then', async ($, on) => {
  const { clock } = await start($, on)
  const seen = app(on, () => answered(listText(OWNER)))
  // The first beat's read of the atom stalls until the test lets it go.
  const gate: { release?: () => void; isArmed: boolean } = { isArmed: true }
  on('state.get', async (_, e, next) => {
    if (gate.isArmed && e.key === 'family') {
      gate.isArmed = false
      await new Promise<void>(resolve => (gate.release = resolve))
    }
    return next(e)
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(gate.release).toBeDefined()
  // Let go after STALL_MS, no question at once (the slot is a minute on), then asked at the slot.
  await clock.advance(STALL_MS + TICK_MS * 2)
  expect(seen.calls).toBe(0)
  await clock.advance(LIVE_MS + TICK_MS)
  expect(seen.calls).toBe(1)
  // A turn ends (a question is wanted), and only then the stalled beat wakes: it is a beat of the past and asks nothing.
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 'w' } as never)
  gate.release!()
  await clock.advance(1)
  expect(seen.calls).toBe(1)
  expect(seen.mostOpen).toBe(1)
})

test('a malformed answer, an error and a refused call each keep the last family and wait for the next slot, and none throws out of a hook', async ($, on) => {
  const { clock } = await start($, on)
  const answers: unknown[] = [answered(listText(OWNER)), answered('<html>not json</html>'), { content: [{ type: 'text', text: 'boom' }], isError: true }, answered('{"half":'), 'refused', answered(listText(OWNER))]
  const seen = app(on, call => {
    const one = answers[Math.min(call - 1, answers.length - 1)]
    if (one === 'refused') throw new Error('server not connected')
    return one
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(await hasSession($, 'Build the compiler')).toBe(true)
  for (let i = 0; i < 4; i++) {
    // Each bad answer is asked about by a turn's end, then the family is still drawn.
    await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: `t${i}` })
    await clock.advance(TICK_MS)
    expect(seen.calls).toBe(i + 2)
    expect(await hasSession($, 'Build the compiler')).toBe(true)
  }
  expect(seen.mostOpen).toBe(1)
})

test('the app is asked every LIVE_MS while a sub-session is live and every IDLE_MS when none is; the store alone is read again every REREAD_MS while one runs', async ($, on) => {
  const { clock, held } = await start($, on)
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  // Live sessions: one more a minute on.
  await clock.advance(LIVE_MS - TICK_MS)
  expect(seen.calls).toBe(1)
  await clock.advance(TICK_MS * 2)
  expect(seen.calls).toBe(2)

  // The store changes under a running sub-session (its own session wrote): the pane has it within a beat, without a question.
  const parser = OWNER.find(one => one.host === 'local_parser')!
  const fresh = keptOf(parser, 5_000)
  fresh.agents[0]!.tokens = 14_000
  expect(await names($)).toContain(tokensText(10_250))
  held.set('agent-watch:rows:eng-local_parser', { value: JSON.parse(JSON.stringify(fresh)), version: 5 })
  await clock.advance(REREAD_MS + TICK_MS)
  expect(seen.calls).toBe(2)
  const after = await names($)
  expect(after).toContain(tokensText(20_250))
  expect(after).not.toContain(tokensText(10_250))
})

test('with no sub-session live the app is asked every five minutes, not every minute', async ($, on) => {
  const { clock } = await start($, on)
  const quiet = OWNER.map(one => ({ ...one, isLive: false, state: 'idle' }))
  const seen = app(on, () => answered(listText(quiet)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  await clock.advance(LIVE_MS * 3)
  expect(seen.calls).toBe(1)
  await clock.advance(IDLE_MS)
  expect(seen.calls).toBe(2)
})

test("this session's own turn ending, and a start_session call, each ask at the next beat; a subagent's turn does not", async ($, on) => {
  const { clock } = await start($, on, { tool: call => (String(call.tool).endsWith('start_session') ? { ok: true } : {}) })
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  await $.agent.spawn({ prompt: 'p', description: 'Find hooks', subagentType: 'Explore' } as AgentSpawnInput)
  await $.turn.complete({ agentId: 'id-Find hooks', reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 'ta' })
  await clock.advance(TICK_MS * 2)
  expect(seen.calls).toBe(1)
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 'tb' })
  expect(seen.calls).toBe(1)
  await clock.advance(TICK_MS)
  expect(seen.calls).toBe(2)
  await $.tool.call({ tool: 'mcp__ccd_session_mgmt__start_session', prompt: 'go' } as never)
  await clock.advance(TICK_MS)
  expect(seen.calls).toBe(3)
})

test("where the app's tools are missing the call is refused: the pane draws this session alone and nothing throws", async ($, on) => {
  const { clock } = await start($, on)
  const seen = app(on, () => {
    throw new Error('no such server')
  })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + IDLE_MS * 2)
  expect(seen.calls).toBe(2)
  const text = await names($)
  expect(text).toContain('THIS SESSION')
  expect(text).not.toContain('Build the compiler')
})

test('a session without the app\'s id never asks', async ($, on) => {
  const clock = mock.clock(on, { now: 10_000 })
  mock.store(on)
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS + IDLE_MS)
  expect(seen.calls).toBe(0)
  expect(await hasSession($, 'Build the compiler')).toBe(false)
})

test('with nobody started the store is not read: nothing is held, no key listed, no row got', async ($, on) => {
  const { clock, hooks } = await start($, on)
  // The app lists sessions, none started by this one.
  const seen = app(on, () => answered(listText(OWNER.map(one => ({ ...one, by: 'local_stranger_root' })))))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const [gets, keys] = [hooks.gets.length, hooks.keys]
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  await $.turn.complete({ reason: 'answer', answer: '', durationMs: 1, isAborted: false, turnId: 't1' })
  await clock.advance(TICK_MS)
  expect(seen.calls).toBe(2)
  expect(hooks.gets.length).toBe(gets)
  expect(hooks.keys).toBe(keys)
  expect(await hasSession($, 'Build the compiler')).toBe(false)
})

test("an ask reads the listed descendants' rows in parallel, and later only the keys not seen before besides: a stranger's rows once, a session reloaded after /clear (a new key for the same host id) as soon as it appears", async ($, on) => {
  const { clock, held, hooks } = await start($, on)
  held.set('agent-watch:rows:eng-stranger', { value: { ...keptOf({ ...OWNER[0]!, host: 'local_stranger' }) }, version: 1 })
  held.set('agent-watch:rows:eng-old', { value: { sessionId: 'eng-old', agents: [], tasks: [], runs: [], tones: {}, background: [], savedAt: 1 }, version: 1 })
  const seen = app(on, () => answered(listText(OWNER)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  hooks.gets.length = 0
  hooks.mostGets = 0
  const keysBefore = hooks.keys
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  // The first ask looks at every key once (the six, the stranger's and the one without an id) and at none twice.
  expect(rowGets(hooks).sort()).toEqual(['agent-watch:rows:eng-local_build', 'agent-watch:rows:eng-local_docs', 'agent-watch:rows:eng-local_lexer', 'agent-watch:rows:eng-local_parser', 'agent-watch:rows:eng-local_review', 'agent-watch:rows:eng-local_tests', 'agent-watch:rows:eng-old', 'agent-watch:rows:eng-stranger'])
  expect(hooks.mostGets).toBeGreaterThan(1)
  expect(hooks.keys).toBe(keysBefore + 1)

  // The next question: the six listed sessions' keys alone are read again; the stranger's and the unnamed one's are not.
  hooks.gets.length = 0
  await clock.advance(LIVE_MS + TICK_MS)
  expect(seen.calls).toBe(2)
  expect([...new Set(rowGets(hooks))].sort()).toEqual(['agent-watch:rows:eng-local_build', 'agent-watch:rows:eng-local_docs', 'agent-watch:rows:eng-local_lexer', 'agent-watch:rows:eng-local_parser', 'agent-watch:rows:eng-local_review', 'agent-watch:rows:eng-local_tests'])

  // The parser is cleared: its rows now sit under a new key, written later. The next ask finds it, reading that key besides the six.
  const cleared = { ...keptOf(OWNER[2]!, 5_000), sessionId: 'eng-cleared', agents: [], main: { model: 'claude-opus-5-5', usd: 99, byModel: { 'opus-5-5': { tokens: 100, usd: 99 } } } }
  expect(await names($)).not.toContain('$108')
  held.set('agent-watch:rows:eng-cleared', { value: cleared, version: 1 })
  hooks.gets.length = 0
  await clock.advance(LIVE_MS + TICK_MS)
  expect(seen.calls).toBe(3)
  expect(rowGets(hooks)).toContain('agent-watch:rows:eng-cleared')
  expect(rowGets(hooks)).not.toContain('agent-watch:rows:eng-stranger')
  expect(rowGets(hooks)).not.toContain('agent-watch:rows:eng-old')
  // The parser's own $99 is in the session's total now (the parser's $4 was in it before, $108 less $95).
  expect(await names($)).toContain('$108')

  // Between questions the store is read again by the known keys alone, and no key is listed.
  const listings = hooks.keys
  hooks.gets.length = 0
  await clock.advance(REREAD_MS * 2)
  expect(rowGets(hooks).length).toBeGreaterThan(0)
  expect(new Set(rowGets(hooks))).not.toContain('agent-watch:rows:eng-stranger')
  expect(hooks.keys).toBe(listings)
})

test('a family is noted as held only once the atom took it: a refused write is tried again with the same list', async ($, on) => {
  const written: unknown[] = []
  let refuse = true
  const fake = {
    state: {
      get: async () => ({ value: [], version: 1 }),
      set: async (_key: unknown, value: unknown) => {
        if (refuse) throw new Error('write refused')
        written.push(value)
        return { isSet: true, version: 2 }
      },
    },
  } as unknown as EngineInterface
  const member = joinRows(descendantsOf(ROOT, parseSessions(listText(OWNER)) ?? []), [])
  const before = heldText()
  await hold(fake, member).catch(() => undefined)
  expect(heldText()).toBe(before)
  refuse = false
  await hold(fake, member)
  expect(written).toHaveLength(1)
  expect(heldText()).toBe(JSON.stringify(member))
})

test('a second session.start (a reload) leaves one set of timers: a tick asks for one more period, not two, and the delayed first beat runs once', async ($, on) => {
  // A clock of the test's own, for it holds each wait as a dispatch the test resolves by hand: a timer that was cancelled asks no further period.
  const waits = { every: [] as (() => void)[], after: [] as (() => void)[] }
  on('clock.now', () => ({ value: 10_000 }))
  on('clock.every', () => new Promise(resolve => waits.every.push(() => resolve({ value: undefined } as never))))
  on('clock.after', () => new Promise(resolve => waits.after.push(() => resolve({ value: undefined } as never))))
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  versioned(on, familyStore(OWNER))
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  const seen = app(on, () => answered(listText(OWNER)))
  const settle = () => new Promise(resolve => setTimeout(resolve, 20))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  // One start asks for these (this mod's other timers too); `follow`'s own are one of each.
  const [every, after] = [waits.every.length, waits.after.length]
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  expect([waits.every.length, waits.after.length]).toEqual([every * 2, after * 2])
  // The delays and a tick come due: the first start's follow timers were cancelled, so one question is asked, and a tick asks for one period fewer than there were.
  const [ticks, delays] = [waits.every.splice(0), waits.after.splice(0)]
  for (const go of [...delays, ...ticks]) go()
  await settle()
  expect(waits.every.length).toBe(every * 2 - 1)
  expect(seen.calls).toBe(1)
  expect(seen.mostOpen).toBe(1)
})

// ---- what a session keeps, and the renewal of what it started -----------------------

test("a started session's rows older than a day are renewed by the session above it with a versioned write, and its own write made in between is never lost", async ($, on) => {
  const clock = mock.clock(on, { now: RENEW_MS * 3 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  const stale = OWNER.slice(0, 3).map(one => ({ ...one }))
  const { held, hooks } = versioned(on, Object.fromEntries(stale.map(one => [`agent-watch:rows:eng-${one.host}`, keptOf(one, 1_000)])))
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  const seen = app(on, () => answered(listText(stale)))
  // The parser kept its rows an hour ago; the build session's are stale and a write of its own lands between the read and the renewal.
  held.set('agent-watch:rows:eng-local_parser', { value: JSON.parse(JSON.stringify(keptOf(OWNER[2]!, RENEW_MS * 3 - 3_600_000))), version: 1 })
  const child = { ...keptOf(OWNER[0]!, 7_777), tasks: [] }
  hooks.beforeVersionedAnswer = key => {
    hooks.beforeVersionedAnswer = undefined
    if (key === 'agent-watch:rows:eng-local_build') held.set(key, { value: JSON.parse(JSON.stringify(child)), version: 2 })
  }
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(seen.calls).toBe(1)
  // The build session's own newer write won: the renewal was refused.
  expect(hooks.refused).toBe(1)
  expect((held.get('agent-watch:rows:eng-local_build')!.value as { savedAt: number }).savedAt).toBe(7_777)
  // The review session's stale rows were renewed to now, nothing else changed in them.
  const review = held.get('agent-watch:rows:eng-local_review')!.value as { savedAt: number; agents: unknown[] }
  expect(review.savedAt).toBe(RENEW_MS * 3 + START_DELAY_MS)
  expect(review.agents).toEqual(keptOf(OWNER[1]!).agents)
  // The parser's, written an hour ago, was left alone.
  expect((held.get('agent-watch:rows:eng-local_parser')!.value as { savedAt: number }).savedAt).toBe(RENEW_MS * 3 - 3_600_000)
})

test("an archived session's rows are renewed too, or the week's expiry would take them from a pane that still draws them", async ($, on) => {
  const clock = mock.clock(on, { now: RENEW_MS * 3 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: ROOT })
  const docs = OWNER.filter(one => one.host === 'local_docs' || one.host === 'local_review')
  const { held } = versioned(on, Object.fromEntries(docs.map(one => [`agent-watch:rows:eng-${one.host}`, keptOf(one, 1_000)])))
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  app(on, () => answered(listText(docs)))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await clock.advance(START_DELAY_MS)
  expect(OWNER.find(one => one.host === 'local_docs')!.isArchived).toBe(true)
  expect((held.get('agent-watch:rows:eng-local_docs')!.value as { savedAt: number }).savedAt).toBe(RENEW_MS * 3 + START_DELAY_MS)
  expect((held.get('agent-watch:rows:eng-local_review')!.value as { savedAt: number }).savedAt).toBe(RENEW_MS * 3 + START_DELAY_MS)
})

test('a session keeps the app\'s id and the orchestrator\'s run beside its rows; one that used no orchestrator writes 0.15.1\'s shape with the id only', async ($, on) => {
  mock.clock(on, { now: 1_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: 'local_me' })
  const { held } = versioned(on, {})
  on('session.id', () => ({ value: 'sess-A' }))
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await $.agent.spawn({ prompt: 'p', description: 'Find hooks', subagentType: 'Explore' } as AgentSpawnInput)
  const plain = held.get('agent-watch:rows:sess-A')!.value as Record<string, unknown>
  expect(plain.hostId).toBe('local_me')
  expect(Object.keys(plain).sort()).toEqual(['agents', 'background', 'hostId', 'main', 'runs', 'savedAt', 'sessionId', 'tasks', 'tones'])
})

test("with task-orchestrator's run open the rows carry its ledger and policy, only the fields the tree reads", TREE, async ($, on) => {
  mock.clock(on, { now: 1_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: 'local_me' })
  const { held } = versioned(on, {})
  on('session.id', () => ({ value: 'sess-A' }))
  on('ui.log', () => ({ value: undefined }))
  engine(on, { value: [] })
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  await $.agent.spawn({ prompt: 'p', description: 'Find hooks', subagentType: 'Explore' } as AgentSpawnInput)
  const rows = held.get('agent-watch:rows:sess-A')!.value as { hostId: string; policy: string; ledger: Record<string, unknown>[] }
  expect(rows.hostId).toBe('local_me')
  expect(rows.policy).toBe('balanced')
  expect(rows.ledger.map(task => `${task.id}:${task.status}`)).toEqual(['T1:running', 'T2:blocked', 'T3:queued'])
  // Each task is stored with the mirrored fields alone (types/index.d.ts, OrchTask): the owner's task has more (its report, its allowed files, its description), a field a task lacks is not written, and nothing extra reaches the store.
  expect(Object.keys(rows.ledger[0]!).sort()).toEqual(['agentId', 'createdAt', 'deps', 'id', 'objective', 'observed', 'requested', 'role', 'startedAt', 'status'])
  expect(rows.ledger[0]).toEqual({ id: 'T1', role: 'builder', objective: 'Write the model', status: 'running', agentId: 'id-T1 builder', deps: [], requested: { model: 'sonnet', effort: 'medium' }, observed: { model: 'claude-sonnet-5-5', effort: 'high', at: 1_100 }, createdAt: 500, startedAt: 1_000 })
  expect(Object.keys(rows.ledger[1]!).sort()).toEqual(['createdAt', 'deps', 'endedAt', 'id', 'objective', 'requested', 'role', 'startedAt', 'status'])
  expect(JSON.stringify(rows.ledger)).not.toMatch(/report|allowedFiles|description/)
})

test("rows kept before the app's id was written beside them are written again at session.start, so a reload is enough to join", async ($, on) => {
  mock.clock(on, { now: 5_000 })
  mock.env(on, { CLAUDE_CODE_HOST_SESSION_ID: 'local_me' })
  const old = { sessionId: 'sess-A', agents: [{ id: 'id-Old', type: 'Explore', description: 'Old search', status: 'completed', startedAt: 100, endedAt: 900, calls: 3, tokens: 40 }], tasks: [], runs: [], tones: {}, background: [], savedAt: 800 }
  const { held } = versioned(on, { 'agent-watch:rows:sess-A': old })
  on('session.id', () => ({ value: 'sess-A' }))
  on('ui.log', () => ({ value: undefined }))
  // No `agent.list`: the start's refresh fails, so only the rejoin can write the rows again.
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const now = held.get('agent-watch:rows:sess-A')!.value as { hostId?: string; savedAt: number; agents: { id: string }[] }
  expect(now.hostId).toBe('local_me')
  expect(now.savedAt).toBe(5_000)
  expect(now.agents.map(row => row.id)).toEqual(['id-Old'])
})

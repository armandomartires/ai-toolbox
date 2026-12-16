// Following the sessions this session started (ADR-0076). The app lists them
// (`ccd_session_mgmt`'s `list_sessions`, `startedBy` naming the one that
// started each), `family.ts` keeps the descendants and joins each to the rows
// it kept in the store (`keep.ts`), and the result is held in one atom, which
// the pane and the band draw from. A call to the app takes seconds, so nothing
// here is ever awaited by a hook that the person waits on: `follow` starts at
// `session.start` and runs from the clock's own tick, one query at a time.
import { atom, read, update } from 'claude-code'
import type { EngineInterface } from 'claude-code'

import type { FamilyMember } from '../types'
import { descendantsOf, joinRows, parseSessions } from './family'
import type { ListedSession } from './family'
import { RENEW_MS, hostIdOf, keptKeys, readKept, renew } from './keep'
import type { KeptRows } from './keep'

// The engine lists a module's $.state reads and writes from the atoms declared
// in that same file, so each module declares the atoms it uses.
const family = atom({ plugin: 'agent-watch', key: 'family' } as const, [])

/** The clock's beat: what is due is decided on each. */
export const TICK_MS = 5_000
/** How soon after `session.start` the first question goes to the app. */
export const START_DELAY_MS = 2_000
/** How often the app is asked while a sub-session is live, and while none is. */
export const LIVE_MS = 60_000
export const IDLE_MS = 5 * 60_000
/** How often the store is read again while a sub-session runs, without asking the app. */
export const REREAD_MS = 5_000
/** The app's call alone, not the store reads after it: one it has not answered in this long is let go, its answer, if one ever comes, dropped; the next question waits for its ordinary slot (`LIVE_MS` the first time). */
export const HUNG_MS = 20_000
/** The most a beat may take in all before it is let go, whatever phase it is in. */
export const STALL_MS = 60_000

/** The app's server and the call this module makes of it. */
const SERVER = 'ccd_session_mgmt'
const LIST = 'list_sessions'

/** Stops the timers `follow` started, so a second `session.start` leaves one set. */
let cancelTimers: (() => void) | undefined
/** When the beat in flight started, and when its call to the app did (none outside it); none while none runs. */
let busySince: number | undefined
let callSince: number | undefined
/** Which beat is current: a late answer of an earlier one changes nothing. */
let generation = 0
/** The clock when the app was last asked and the store last read, whether an event asked for a question at the next beat, and the slot to wait when it is not the ordinary one. */
let askedAt = Number.NEGATIVE_INFINITY
let readAt = Number.NEGATIVE_INFINITY
let isWanted = false
let slotMs: number | undefined
/** What the app last listed of this session's descendants, so the store alone can be read again. */
let listed: ListedSession[] = []
/** Which host each store key holds rows for (every key looked at), and the rows of the keys that belong to a listed session. */
const hostOfKey = new Map<string, string>()
const heldRows = new Map<string, KeptRows>()
/** The keys looked at that held no app id (rows 0.15.1 or earlier wrote), and when: looked at again after `IDLE_MS`, for a session that reloaded since. */
const unhosted = new Map<string, number>()
let lastText = ''
let lastNote = ''

/** The held family's last text, for a test. */
export const heldText = (): string => lastText

/** One debug-log line each time what the follower found changes (ADR-0048's way for a live failure), and none while it stays the same. */
function noteOnce($: EngineInterface, said: string): void {
  if (said === lastNote) return
  lastNote = said
  $.ui.log(`agent-watch: family ${said}`, { to: 'debug' })
}

/** The text of an MCP answer's first text block, or undefined when it holds none or reports an error. */
const textOf = (result: { content?: unknown; isError?: unknown } | undefined): string | undefined => {
  if (result === undefined || result.isError === true || !Array.isArray(result.content)) return undefined
  const block = (result.content as unknown[]).find((one): one is { text: string } => typeof one === 'object' && one !== null && typeof (one as { text?: unknown }).text === 'string')
  return block?.text
}

/** Holds `next` in the atom unless it is what it holds: a redraw costs, and the figures rarely move. What was held is noted only once the write has gone through. */
export async function hold($: EngineInterface, next: FamilyMember[]): Promise<void> {
  const text = JSON.stringify(next)
  if (text === lastText) return
  await update($, family, () => next)
  lastText = text
}

/** The keys to read: with `fresh`, the keys not looked at yet (and those that held no id, `IDLE_MS` on) as well as every listed session's; else the listed sessions' alone. */
async function keysToRead($: EngineInterface, at: number, fresh: boolean): Promise<string[]> {
  const ids = new Set(listed.map(one => one.id))
  const wanted = new Set([...hostOfKey].filter(([, host]) => ids.has(host)).map(([key]) => key))
  if (fresh) {
    const keys = await keptKeys($)
    for (const key of keys) {
      const was = unhosted.get(key)
      if (!hostOfKey.has(key) && (was === undefined || at - was >= IDLE_MS)) wanted.add(key)
    }
    // A key that left the store is forgotten.
    const all = new Set(keys)
    for (const key of [...hostOfKey.keys(), ...heldRows.keys(), ...unhosted.keys()]) {
      if (!all.has(key)) {
        hostOfKey.delete(key)
        heldRows.delete(key)
        unhosted.delete(key)
      }
    }
  }
  return [...wanted]
}

/** Joins the listed descendants to the store's rows, holds the result, and renews the used rows a day old. `fresh`: look at keys not seen before too. */
async function join($: EngineInterface, run: number, fresh: boolean): Promise<void> {
  const at = await $.clock.now()
  const read = await readKept($, await keysToRead($, at, fresh))
  if (run !== generation) return
  const ids = new Set(listed.map(one => one.id))
  for (const { key, rows } of read) {
    // A read that gave nothing for a key already known (it failed, or the key was rewritten that moment) keeps what is held and is read again next time; the sweep of the key list forgets a key that left the store.
    if (rows === undefined && hostOfKey.has(key)) continue
    if (rows?.hostId === undefined || rows.hostId === '') {
      hostOfKey.delete(key)
      heldRows.delete(key)
      unhosted.set(key, at)
      continue
    }
    unhosted.delete(key)
    hostOfKey.set(key, rows.hostId)
    if (ids.has(rows.hostId)) heldRows.set(key, rows)
    else heldRows.delete(key)
  }
  for (const key of [...heldRows.keys()]) if (!ids.has(hostOfKey.get(key) ?? '')) heldRows.delete(key)
  const members = joinRows(listed, [...heldRows.values()])
  await hold($, members)
  readAt = at
  // Rows a day old are written again, an archived session's too: the week's expiry would take them from a pane that still draws them.
  await Promise.all(members.map(async member => (member.rows !== undefined && at - (member.rows.savedAt ?? 0) > RENEW_MS ? renew($, member.rows.sessionId, at) : undefined)))
}

/** Asks the app who this session started, then joins. A failed or malformed answer keeps what is held; with nobody started nothing is held and the store is not read. */
async function ask($: EngineInterface, run: number): Promise<void> {
  if (run !== generation) return
  const host = hostIdOf()
  if (host === undefined) return
  // Where the app's tools are missing (a terminal session) the call rejects: nothing is held, and the next slot asks again.
  callSince = await $.clock.now()
  const result = await $.mcp
    .call(SERVER, LIST, { linked: true, include_archived: true, limit: 100 })
    .catch((error: unknown) => {
      noteOnce($, `list_sessions failed: ${error instanceof Error ? error.message : String(error)}`)
      return undefined
    })
  if (run === generation) callSince = undefined
  if (result === undefined || run !== generation) return
  const sessions = parseSessions(textOf(result))
  if (sessions === undefined) {
    noteOnce($, `list_sessions gave no list${result.isError === true ? ' (an error)' : ''}`)
    return
  }
  listed = descendantsOf(host, sessions)
  noteOnce($, `${listed.length} started`)
  if (listed.length === 0) {
    hostOfKey.clear()
    heldRows.clear()
    unhosted.clear()
    await hold($, [])
    readAt = await $.clock.now()
    return
  }
  await join($, run, true)
}

/**
 * One beat. Due work is one of: a question to the app (an event asked for
 * one, or the last was `LIVE_MS` ago with a sub-session live, `IDLE_MS` ago
 * with none), else the store read again while a sub-session is live. A beat
 * still in flight holds the next off: until its call to the app has gone
 * `HUNG_MS` unanswered (or the beat `STALL_MS` in all), when it is let go and
 * the next question waits for an ordinary slot, `LIVE_MS` after the let-go.
 */
export async function beat($: EngineInterface): Promise<void> {
  const at = await $.clock.now()
  if (busySince !== undefined) {
    const isHung = (callSince !== undefined && at - callSince >= HUNG_MS) || at - busySince >= STALL_MS
    if (!isHung) return
    askedAt = at
    slotMs = LIVE_MS
    // A question asked for meanwhile stays asked for: it waits for the slot (`slotMs`), not for the next beat.
    callSince = undefined
  }
  const run = ++generation
  busySince = at
  try {
    const held = await read($, family)
    if (run !== generation) return
    const isLive = held.some(member => member.isLive)
    if ((isWanted && slotMs === undefined) || at - askedAt >= (slotMs ?? (isLive ? LIVE_MS : IDLE_MS))) {
      isWanted = false
      slotMs = undefined
      askedAt = at
      await ask($, run)
    } else if (isLive && listed.length > 0 && at - readAt >= REREAD_MS) {
      await join($, run, false)
    }
  } catch {
    // A failed beat keeps the family held and waits for the next.
  } finally {
    if (run === generation) {
      busySince = undefined
      callSince = undefined
    }
  }
}

/**
 * Asks the app at the next beat: this session's turn ended, or it started a
 * session. A flag and nothing more, so no hook waits for it and none can throw.
 */
export const askSoon = (): void => {
  isWanted = true
}

/**
 * Starts following, at `session.start`: the first question goes after
 * `START_DELAY_MS`, then the beats run on the clock. Never awaited by the
 * hook, and a beat never throws out of the timer. A second start (a reload
 * that runs it again) stops the first's timers and begins afresh.
 */
export function follow($: EngineInterface): void {
  cancelTimers?.()
  generation++
  busySince = undefined
  callSince = undefined
  askedAt = Number.NEGATIVE_INFINITY
  readAt = Number.NEGATIVE_INFINITY
  isWanted = true
  slotMs = undefined
  listed = []
  hostOfKey.clear()
  heldRows.clear()
  unhosted.clear()
  lastText = ''
  lastNote = ''
  const first = $.clock.after(START_DELAY_MS, () => void beat($).catch(() => undefined))
  const every = $.clock.every(TICK_MS, () => void beat($).catch(() => undefined))
  cancelTimers = () => {
    first.cancel()
    every.cancel()
  }
}

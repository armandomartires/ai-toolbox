/**
 * project-workflow's session adapter for Pi (S019.T059, ADR-0077, ADR-0073
 * clause 6): a Pi extension, loaded globally from ~/.pi/agent/extensions/
 * (scripts/install.sh writes that entry; no per-project .pi/extensions, which
 * need project trust). Pi is a client for skills and this adapter only.
 *
 * On `session_start` (startup, new, resume, fork; not reload) it runs the
 * Claude Code adapter's session-start.sh, the one owner of that text, and
 * keeps the answer in a promise: Pi does not wait on the handler. On the first
 * user-typed `before_agent_start` after it, the text goes into the session
 * once as a hidden custom message (event.messageType "user", not a run a custom
 * message started). On `session_shutdown` with reason `quit` it runs
 * session-end.sh, which only flags a missing handover on stderr. A failing or
 * silent run injects nothing and throws nothing, so Pi carries on. Silent
 * outside a repository with the .ai/ layer (the scripts are).
 *
 * Events and fields as in Pi 1.10.0's docs/extensions.md and
 * dist/core/extensions/types.d.ts (SessionStartEvent, SessionShutdownEvent,
 * BeforeAgentStartEvent and its result); tested with Pi 1.10.0 (2026-12-18).
 * Installed as ~/.pi/agent/extensions/project-workflow-session.ts, a re-export
 * of this file at its installed path under ~/.agents/skills/.
 */
import { execFile } from 'node:child_process'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

type Ctx = { cwd?: string; sessionManager?: { getSessionId?: () => string } }
type Pi = { on: (name: string, handler: (event: any, ctx: Ctx) => any) => unknown }
/** Runs one Claude Code adapter script ('session-start.sh' or 'session-end.sh') on this stdin. */
export type Run = (script: string, stdin: string) => Promise<string>

const ADAPTERS = join(dirname(fileURLToPath(import.meta.url)), '..', 'claude-code')

/** The script, fed the hook input it expects; '' on any failure. */
export const runScript: Run = (script, stdin) =>
  new Promise((resolve) => {
    try {
      const child = execFile('bash', [join(ADAPTERS, script)], { encoding: 'utf8', timeout: 30_000 }, (err, out) =>
        resolve(err ? '' : String(out)),
      )
      child.stdin?.on('error', () => {})
      child.stdin?.end(stdin)
    } catch { resolve('') }
  })

const hookInput = (ctx: Ctx, hook_event_name: string, source: string) =>
  JSON.stringify({ session_id: ctx.sessionManager?.getSessionId?.() ?? '', cwd: ctx.cwd ?? process.cwd(), hook_event_name, source })

export function piSessionModel(run: Run = runScript) {
  return (pi: Pi) => {
    let pending: Promise<string> | undefined
    pi.on('session_start', (event, ctx) => {
      if (event?.reason === 'reload') return
      pending = run('session-start.sh', hookInput(ctx, 'SessionStart', event.reason)).then((t) => String(t ?? '').trim(), () => '')
    })
    pi.on('before_agent_start', async (event) => {
      if (event?.messageType !== 'user' || !pending) return
      const text = await pending
      pending = undefined
      if (!text) return
      return { message: { customType: 'project-workflow-session', content: text, display: false } }
    })
    pi.on('session_shutdown', async (event, ctx) => {
      if (event?.reason !== 'quit') return
      try { await run('session-end.sh', hookInput(ctx, 'SessionEnd', 'quit')) } catch { /* best effort */ }
    })
  }
}

export default piSessionModel()

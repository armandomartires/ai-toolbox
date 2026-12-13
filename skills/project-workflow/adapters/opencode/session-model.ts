/**
 * project-workflow's session adapter for OpenCode 1.x (S020.T009, ADR-0073
 * clause 6 in ai-toolbox), start only: OpenCode 1.18.35 has no session-end
 * event (session.idle fires after every response, dispose at unload), so a
 * session's end relies on the AGENTS.md fallback line (handover.sh write).
 *
 * On `session.created` (top-level sessions only, not subagents) it runs the
 * Claude Code adapter's session-start.sh, the one owner of that text: doctor.sh's
 * lines, a stop instruction when doctor exits 2, and the task's last handover.
 * The text joins that session's system prompt through
 * experimental.chat.system.transform, since OpenCode has no stdout-to-context
 * hook. If that hook sees a session before its session.created arrives, it
 * starts the run itself, in the plugin's directory. The event hook does no
 * I/O: OpenCode awaits it while it creates the session. Silent outside a
 * repository with the .ai/ layer (the script is).
 *
 * v1 plugin API (event, experimental.chat.system.transform) as in
 * @opencode-ai/plugin 1.19.0's dist/index.d.ts and the SDK's
 * EventSessionCreated, installed under ~/.config/opencode/node_modules;
 * tested with OpenCode 1.18.35 (2026-12-13). The 2.x API is another one.
 * Installed by scripts/install.sh as ~/.config/opencode/plugins/project-workflow-session.ts.
 */
import { execFile } from 'node:child_process'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

type SessionInfo = { id?: string; directory?: string; parentID?: string }
type PluginEvent = { type: string; properties?: { info?: SessionInfo } }
export type Run = (stdin: string) => Promise<string>

export const START = join(dirname(fileURLToPath(import.meta.url)), '..', 'claude-code', 'session-start.sh')

/** session-start.sh, fed the hook input it expects; '' on any failure. */
export const runStart: Run = (stdin) =>
  new Promise((resolve) => {
    const child = execFile('bash', [START], { encoding: 'utf8', timeout: 30_000 }, (err, out) =>
      resolve(err ? '' : String(out)),
    )
    child.stdin?.end(stdin)
  })

export function sessionModel(run: Run = runStart) {
  const pending = new Map<string, Promise<string>>()
  const children = new Set<string>()
  const start = (id: string, cwd: string) => {
    const stdin = JSON.stringify({ session_id: id, cwd, hook_event_name: 'SessionStart', source: 'startup' })
    pending.set(id, run(stdin).then((t) => t.trim(), () => ''))
  }
  return async (input: { directory: string }) => ({
    event: async ({ event }: { event: PluginEvent }) => {
      if (event.type !== 'session.created') return
      const info = event.properties?.info
      if (!info?.id) return
      if (info.parentID) children.add(info.id)
      else if (!pending.has(info.id)) start(info.id, info.directory || input.directory)
    },
    'experimental.chat.system.transform': async (
      i: { sessionID?: string }, o: { system: string[] },
    ) => {
      const id = i.sessionID
      if (!id || children.has(id)) return
      if (!pending.has(id)) start(id, input.directory)
      const text = await pending.get(id)
      if (text) o.system.push(text)
    },
  })
}

export default { id: 'project-workflow-session', server: sessionModel() }

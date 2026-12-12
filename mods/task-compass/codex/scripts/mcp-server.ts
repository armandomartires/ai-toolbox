/**
 * task-compass for Codex: an MCP stdio server exposing the `story` tool on
 * core/ (story.ts and board.ts here are byte-identical copies of
 * mods/task-compass/core/; check-mods.py rule 10). Plain node, no SDK:
 * newline-delimited JSON-RPC 2.0 on stdin and stdout, as MCP's stdio
 * transport is. Run as `node mcp-server.ts` (Node 22.18 or later strips the
 * types). The board is <project>/.ai/GOALS.md, the project found by
 * storyFolder (never a folder inside a .ai/) from the call's `cwd`, else
 * TASK_COMPASS_DIR, else the server's working directory. Codex starts the
 * server in the plugin's own folder (.mcp.json `"cwd": "."`, since it leaves
 * ${PLUGIN_ROOT} literal there) and tells it no project, so there the call
 * must name the session's folder (S019.T027).
 */
import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { isAbsolute, join } from 'node:path'
import { createInterface } from 'node:readline'

import { STATUSES } from './board.ts'
import { isMain } from './main.ts'
import { CONF_UNREADABLE, confProblem, forgeDecline, isForge, trackerOf } from './tracker.ts'
import { answerStory, GOALS_PATH, STORY_DESCRIPTION, storyFolder } from './story.ts'
import type { StoryInput } from './story.ts'

export const SERVER = { name: 'task-compass', version: '0.2.0' }
const PROTOCOL = '2025-06-18'

export const STORY_TOOL = {
  name: 'story',
  description: `${STORY_DESCRIPTION} On a project whose tracker.conf names gitlab or github it writes nothing.`,
  inputSchema: {
    type: 'object',
    properties: {
      story: { type: 'string', description: 'The story id, <sprint>.<story>, e.g. "3.2".' },
      status: { type: 'string', enum: STATUSES, description: "The story's new status." },
      cwd: {
        type: 'string',
        description: "The session's working folder, as an absolute path. Codex starts this server in the plugin's own folder, so pass it on every call.",
      },
    },
    required: ['story'],
  },
}

export const ASK_CWD = "Pass cwd, the session's working folder, as an absolute path"
const BAD_CWD = 'cwd must be the absolute path of an existing folder'

/** A folder holding .codex-plugin/: the plugin's own, where Codex starts this server. */
const isPluginFolder = (dir: string) => existsSync(join(dir, '.codex-plugin'))

/** The folder the board is looked for from: the call's cwd, else `dir`; an error when neither names a project. */
const startOf = (dir: string, cwd: unknown): { dir: string } | { error: string } => {
  if (cwd !== undefined) {
    const ok = typeof cwd === 'string' && isAbsolute(cwd) && existsSync(cwd) && statSync(cwd).isDirectory()
    return ok ? { dir: cwd } : { error: `${BAD_CWD}; got ${JSON.stringify(cwd)}. Nothing was written.` }
  }
  if (isPluginFolder(dir)) return { error: `${ASK_CWD}: this server runs in its plugin folder (${dir}) and cannot tell which project's board to use. Nothing was written.` }

  return { dir }
}

/** The story tool's answer and whether it is an error. */
export const storyCall = (dir: string, input: StoryInput & { cwd?: unknown }): { text: string; isError: boolean } => {
  const start = startOf(dir, input.cwd)
  if ('error' in start) return { text: start.error, isError: true }
  const { cwd: _cwd, ...rest } = input

  return { text: runStory(start.dir, rest), isError: false }
}

/** The story tool on the board of the project `dir` lies in: answers, and writes the file when the status changed. */
export const runStory = (dir: string, input: StoryInput): string => {
  const folder = storyFolder(dir, existsSync)
  const conf = join(folder, 'tracker.conf')
  // Anything that is not a regular file is absent, as tracker_lib.py's isfile has it; a read that fails is reported.
  let text: string | undefined
  try {
    text = statSync(conf).isFile() ? readFileSync(conf, 'utf8') : undefined
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== 'ENOENT') return confProblem(CONF_UNREADABLE)
  }
  const tracker = trackerOf(text)
  if ('error' in tracker) return confProblem(tracker.error)
  if (isForge(tracker)) return forgeDecline(tracker)
  const file = join(folder, GOALS_PATH)
  const answer = answerStory(existsSync(file) ? readFileSync(file, 'utf8') : undefined, input, new Date().toISOString().slice(0, 10))
  if (answer.markdown !== undefined) writeFileSync(file, answer.markdown, 'utf8')

  return answer.result
}

type Message = { jsonrpc?: unknown; id?: unknown; method?: unknown; params?: unknown }
type Reply = { jsonrpc: '2.0'; id: unknown; result?: unknown; error?: { code: number; message: string } }

const ok = (id: unknown, result: unknown): Reply => ({ jsonrpc: '2.0', id, result })
const fail = (id: unknown, code: number, message: string): Reply => ({ jsonrpc: '2.0', id, error: { code, message } })

/** One JSON-RPC message in, its reply out; undefined for a notification, which gets none. */
export const handle = (message: Message, dir: string): Reply | undefined => {
  const isRequest = message.id !== undefined && message.id !== null
  const id = message.id ?? null
  if (message.jsonrpc !== '2.0' || typeof message.method !== 'string') {
    return fail(id, -32600, 'Invalid Request')
  }
  if (!isRequest) return undefined
  const params = (typeof message.params === 'object' && message.params !== null ? message.params : {}) as Record<string, unknown>
  switch (message.method) {
    case 'initialize':
      return ok(id, {
        protocolVersion: typeof params.protocolVersion === 'string' ? params.protocolVersion : PROTOCOL,
        capabilities: { tools: {} },
        serverInfo: SERVER,
      })
    case 'ping':
      return ok(id, {})
    case 'tools/list':
      return ok(id, { tools: [STORY_TOOL] })
    case 'tools/call': {
      if (params.name !== 'story') return fail(id, -32602, `Unknown tool: ${String(params.name)}`)
      const args = (typeof params.arguments === 'object' && params.arguments !== null ? params.arguments : {}) as StoryInput
      try {
        const { text, isError } = storyCall(dir, args)

        return ok(id, { content: [{ type: 'text', text }], isError })
      } catch (error) {
        const why = error instanceof Error ? error.message : String(error)

        return ok(id, { content: [{ type: 'text', text: `story failed: ${why}` }], isError: true })
      }
    }
    default:
      return fail(id, -32601, `Method not found: ${message.method}`)
  }
}

/** A line of stdin as a reply line; undefined when nothing is to be sent. */
export const answerLine = (line: string, dir: string): string | undefined => {
  if (line.trim() === '') return undefined
  let message: unknown
  try {
    message = JSON.parse(line)
  } catch {
    return JSON.stringify(fail(null, -32700, 'Parse error'))
  }
  if (typeof message !== 'object' || message === null || Array.isArray(message)) {
    return JSON.stringify(fail(null, -32600, 'Invalid Request'))
  }
  const reply = handle(message as Message, dir)

  return reply === undefined ? undefined : JSON.stringify(reply)
}

if (isMain(import.meta.url)) {
  const dir = process.env.TASK_COMPASS_DIR || process.cwd()
  createInterface({ input: process.stdin }).on('line', line => {
    const out = answerLine(line, dir)
    if (out !== undefined) process.stdout.write(`${out}\n`)
  })
}

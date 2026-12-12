// The Codex bundle's MCP server and SessionStart hook, on node's test runner:
//   node --test mods/task-compass/codex/scripts/codex.test.ts
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { after, test } from 'node:test'
import { fileURLToPath } from 'node:url'

import { answerLine, handle, STORY_TOOL } from './mcp-server.ts'
import { folderOf, sessionStart } from './session-start.ts'
import { isMain } from './main.ts'

const bundle = join(dirname(fileURLToPath(import.meta.url)), '..')

const here = dirname(fileURLToPath(import.meta.url))
const dirs: string[] = []
after(() => dirs.forEach(dir => rmSync(dir, { recursive: true, force: true })))

// A dated sprint: the story tool stamps the dates of one that has none (below).
const GOALS = '## Sprint 1 — Ports\nDates: 2026-01-01 →\n- [x] OpenCode port\n- [>] Codex port\n- [ ] Marketplace entry\n'
const folder = (goals?: string) => {
  const dir = mkdtempSync(join(tmpdir(), 'compass-cx-'))
  dirs.push(dir)
  if (goals !== undefined) {
    mkdirSync(join(dir, '.ai'))
    writeFileSync(join(dir, '.ai', 'GOALS.md'), goals)
  }
  return dir
}

test('initialize answers with the client protocol, tools capability and server info', () => {
  const reply = handle({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-03-26' } }, folder())
  assert.deepEqual(reply, {
    jsonrpc: '2.0',
    id: 1,
    result: { protocolVersion: '2025-03-26', capabilities: { tools: {} }, serverInfo: { name: 'task-compass', version: '0.2.0' } },
  })
})

test('a notification gets no reply; ping and tools/list answer', () => {
  assert.equal(handle({ jsonrpc: '2.0', method: 'notifications/initialized' }, folder()), undefined)
  assert.deepEqual(handle({ jsonrpc: '2.0', id: 'p', method: 'ping' }, folder()), { jsonrpc: '2.0', id: 'p', result: {} })
  const list = handle({ jsonrpc: '2.0', id: 2, method: 'tools/list' }, folder())
  assert.deepEqual(list?.result, { tools: [STORY_TOOL] })
  assert.deepEqual(STORY_TOOL.inputSchema.required, ['story'])
})

test('tools/call story sets the status in .ai/GOALS.md', () => {
  const dir = folder(GOALS)
  const reply = handle({ jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'story', arguments: { story: '1.2', status: 'done' } } }, dir)
  assert.deepEqual(reply?.result, { content: [{ type: 'text', text: 'Story 1.2 "Codex port" is now Done.' }], isError: false })
  assert.equal(readFileSync(join(dir, '.ai', 'GOALS.md'), 'utf8'), GOALS.replace('- [>] Codex port', '- [x] Codex port'))
})

test('a server or session started in the board\'s own .ai/ folder uses the project\'s board, never .ai/.ai (S019.T002)', () => {
  const dir = folder(GOALS)
  const inside = join(dir, '.ai')
  const reply = handle({ jsonrpc: '2.0', id: 7, method: 'tools/call', params: { name: 'story', arguments: { story: '1.3', status: 'in_progress' } } }, inside)
  assert.deepEqual(reply?.result, { content: [{ type: 'text', text: 'Story 1.3 "Marketplace entry" is now In progress.' }], isError: false })
  assert.equal(readFileSync(join(dir, '.ai', 'GOALS.md'), 'utf8'), GOALS.replace('- [ ] Marketplace entry', '- [>] Marketplace entry'))
  assert.equal(existsSync(join(inside, '.ai')), false)
  assert.match(JSON.parse(sessionStart(inside)).hookSpecificOutput.additionalContext, /Marketplace entry/)
})

test('errors: unknown tool, unknown method, invalid request, parse error', () => {
  assert.equal(handle({ jsonrpc: '2.0', id: 4, method: 'tools/call', params: { name: 'nope' } }, folder())?.error?.code, -32602)
  assert.equal(handle({ jsonrpc: '2.0', id: 5, method: 'resources/list' }, folder())?.error?.code, -32601)
  assert.equal(handle({ id: 6, method: 'ping' }, folder())?.error?.code, -32600)
  assert.deepEqual(JSON.parse(answerLine('{not json', folder()) ?? ''), { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } })
  assert.equal(answerLine('   ', folder()), undefined)
  assert.equal(JSON.parse(answerLine('[1]', folder()) ?? '').error.code, -32600)
})

test('the server runs over stdio as a process, one reply line per request', () => {
  const dir = folder(GOALS)
  const input = [
    { jsonrpc: '2.0', id: 1, method: 'initialize', params: {} },
    { jsonrpc: '2.0', method: 'notifications/initialized' },
    { jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'story', arguments: { story: '1.3', status: 'in_progress' } } },
  ].map(line => JSON.stringify(line)).join('\n') + '\n'
  const run = spawnSync(process.execPath, [join(here, 'mcp-server.ts')], { input, encoding: 'utf8', env: { ...process.env, TASK_COMPASS_DIR: dir } })
  const lines = run.stdout.trim().split('\n').map(line => JSON.parse(line))
  assert.deepEqual(lines.map(line => line.id), [1, 2], run.stderr)
  assert.match(lines[1].result.content[0].text, /Story 1\.3 "Marketplace entry" is now In progress\./)
  assert.match(readFileSync(join(dir, '.ai', 'GOALS.md'), 'utf8'), /- \[>\] Marketplace entry/)
})

test('the SessionStart hook prints the open stories as additional context', () => {
  const out = JSON.parse(sessionStart(folder(GOALS)))
  assert.equal(out.hookSpecificOutput.hookEventName, 'SessionStart')
  const context: string = out.hookSpecificOutput.additionalContext
  assert.match(context, /^task-compass: Current sprint \(\.ai\/GOALS\.md\): Sprint 1 — Ports\. Open stories:/)
  assert.match(context, /1\.2 Codex port \[In progress\]\n {2}1\.3 Marketplace entry \[To do\]/)
  assert.doesNotMatch(context, /OpenCode port/)
  assert.match(JSON.parse(sessionStart(folder())).hookSpecificOutput.additionalContext, /no sprint board/)
})

test('the hook reads cwd from its stdin JSON, and runs as a process', () => {
  const dir = folder(GOALS)
  assert.equal(folderOf(JSON.stringify({ hook_event_name: 'SessionStart', cwd: dir })), dir)
  assert.equal(folderOf('not json'), process.cwd())
  const run = spawnSync(process.execPath, [join(here, 'session-start.ts')], { input: JSON.stringify({ cwd: dir }), encoding: 'utf8' })
  assert.equal(run.status, 0, run.stderr)
  assert.match(JSON.parse(run.stdout).hookSpecificOutput.additionalContext, /1\.2 Codex port/)
})

test('a story call that throws answers isError, not a crashed server', () => {
  const dir = folder()
  mkdirSync(join(dir, '.ai', 'GOALS.md'), { recursive: true })
  const reply = handle({ jsonrpc: '2.0', id: 7, method: 'tools/call', params: { name: 'story', arguments: { story: '1.2', status: 'done' } } }, dir)
  const result = reply?.result as { isError: boolean; content: { text: string }[] }
  assert.equal(result.isError, true)
  assert.match(result.content[0].text, /^story failed: /)
})

test('isMain matches the entry script by real path, ignoring case on Windows', () => {
  const self = fileURLToPath(import.meta.url)
  assert.equal(isMain(import.meta.url, self), true)
  assert.equal(isMain(import.meta.url, ''), false)
  assert.equal(isMain(import.meta.url, join(dirname(self), 'mcp-server.ts')), false)
  if (process.platform === 'win32') assert.equal(isMain(import.meta.url, self.toUpperCase()), true)
})

const FORGE = 'tracker = github\ngithub_repo = group/demo\n'
const withConf = (conf: string) => {
  const dir = folder()
  writeFileSync(join(dir, 'tracker.conf'), conf)
  return dir
}
const storyCall = (dir: string) =>
  handle({ jsonrpc: '2.0', id: 9, method: 'tools/call', params: { name: 'story', arguments: { story: '1.1', status: 'done' } } }, dir)
const textOf = (reply: ReturnType<typeof handle>) => (reply?.result as { content: { text: string }[] }).content[0].text

test('on a forge tracker the story call declines and creates no file, in process and as a process', () => {
  const dir = withConf(FORGE)
  const text = textOf(storyCall(dir))
  assert.match(text, /github group\/demo/)
  assert.match(text, /no GOALS\.md is written/)
  assert.equal(existsSync(join(dir, '.ai')), false)
  const input = JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'story', arguments: { story: '1.1', status: 'done' } } }) + '\n'
  const run = spawnSync(process.execPath, [join(here, 'mcp-server.ts')], { input, encoding: 'utf8', env: { ...process.env, TASK_COMPASS_DIR: dir } })
  assert.match(JSON.parse(run.stdout.trim()).result.content[0].text, /no GOALS\.md is written/, run.stderr)
  assert.equal(existsSync(join(dir, '.ai')), false)
})

test('SessionStart on a forge tracker prints the forge pointer, not the missing board', () => {
  const context: string = JSON.parse(sessionStart(withConf(FORGE))).hookSpecificOutput.additionalContext
  assert.match(context, /^task-compass: This project tracks its work on github group\/demo/)
  assert.doesNotMatch(context, /No \.ai\/GOALS\.md|no sprint board/)
})

test('an invalid tracker.conf is reported by the story call and SessionStart, and nothing is written', () => {
  const dir = withConf('tracker = svn\n')
  assert.match(textOf(storyCall(dir)), /^Compass cannot read this project's tracker\.conf: .*svn/)
  assert.match(JSON.parse(sessionStart(dir)).hookSpecificOutput.additionalContext, /Compass cannot read this project's tracker\.conf: .*svn/)
  assert.equal(existsSync(join(dir, '.ai')), false)
})

test('a files tracker behaves as before', () => {
  const dir = folder(GOALS)
  writeFileSync(join(dir, 'tracker.conf'), 'tracker = files\n')
  assert.equal(textOf(storyCall(dir)), 'Story 1.1 "OpenCode port" is now Done.')
  assert.match(JSON.parse(sessionStart(dir)).hookSpecificOutput.additionalContext, /Current sprint/)
})

test('a tracker.conf that is a folder means files, as tracker_lib has it', () => {
  const dir = folder(GOALS)
  mkdirSync(join(dir, 'tracker.conf'))
  assert.equal(textOf(storyCall(dir)), 'Story 1.1 "OpenCode port" is now Done.')
  assert.match(JSON.parse(sessionStart(dir)).hookSpecificOutput.additionalContext, /Current sprint/)
})

test('a tracker.conf that cannot be read is reported once by the story call and SessionStart, and nothing is written', () => {
  const dir = `${folder(GOALS)}\0`
  const said = "Compass cannot read this project's tracker.conf: the file is not readable. No GOALS.md is written."
  assert.equal(textOf(storyCall(dir)), said)
  assert.equal(JSON.parse(sessionStart(dir)).hookSpecificOutput.additionalContext, `task-compass: ${said}`)
  assert.equal(readFileSync(join(dir.slice(0, -1), '.ai', 'GOALS.md'), 'utf8'), GOALS)
})

test('a tracker.conf error carries the file name once, and a byte order mark is refused', () => {
  const dir = withConf('tracker = files\nhost = x\n')
  assert.equal(
    textOf(storyCall(dir)),
    "Compass cannot read this project's tracker.conf:2: unknown key 'host'. Known: tracker, gitlab_project, github_repo. Fix the declaration; no GOALS.md is written.",
  )
  const bom = folder(GOALS)
  writeFileSync(join(bom, 'tracker.conf'), '\uFEFFtracker = files\n')
  assert.match(textOf(storyCall(bom)), /tracker\.conf:1: the file starts with a byte-order mark; save it as UTF-8 without one/)
  assert.equal(readFileSync(join(bom, '.ai', 'GOALS.md'), 'utf8'), GOALS)
})

// S019.T027 (ad-hoc 076): Codex 0.154 reads .codex-plugin/plugin.json and .mcp.json, leaves
// ${PLUGIN_ROOT} literal in .mcp.json, and starts the server with "cwd": "." in the plugin's
// own folder, telling it no project. The story tool is told the session's folder instead.
const pluginFolder = () => {
  const dir = folder()
  mkdirSync(join(dir, '.codex-plugin'))
  writeFileSync(join(dir, '.codex-plugin', 'plugin.json'), '{}')
  return dir
}
const call = (dir: string, args: Record<string, unknown>) =>
  handle({ jsonrpc: '2.0', id: 9, method: 'tools/call', params: { name: 'story', arguments: args } }, dir)?.result as {
    content: { text: string }[]
    isError: boolean
  }

test('the bundle is laid out as Codex loads it: .codex-plugin/plugin.json, and a .mcp.json that starts from the plugin folder', () => {
  assert.equal(existsSync(join(bundle, 'plugin.json')), false)
  assert.equal(existsSync(join(bundle, 'mcp.json')), false)
  const manifest = JSON.parse(readFileSync(join(bundle, '.codex-plugin', 'plugin.json'), 'utf8'))
  assert.equal(manifest.version, '0.2.0')
  for (const key of ['hooks', 'skills', 'mcpServers']) assert.ok(existsSync(join(bundle, manifest[key])), `${key}: ${manifest[key]}`)
  assert.equal(manifest.mcpServers, './.mcp.json')
  const mcp = readFileSync(join(bundle, '.mcp.json'), 'utf8')
  assert.doesNotMatch(mcp, /PLUGIN_ROOT/)
  const server = JSON.parse(mcp).mcpServers['task-compass']
  assert.equal(server.cwd, '.')
  assert.ok(existsSync(join(bundle, server.args[0])), server.args[0])
})

test('tools/list offers cwd, the session folder, and still requires only story', () => {
  const schema = STORY_TOOL.inputSchema as { properties: Record<string, { type: string }>; required: string[] }
  assert.equal(schema.properties.cwd?.type, 'string')
  assert.deepEqual(schema.required, ['story'])
})

test('a story call with cwd uses that project, wherever the server runs', () => {
  const project = folder(GOALS)
  const reply = call(pluginFolder(), { story: '1.3', status: 'review', cwd: project })
  assert.deepEqual(reply, { content: [{ type: 'text', text: 'Story 1.3 "Marketplace entry" is now In review.' }], isError: false })
  assert.match(readFileSync(join(project, '.ai', 'GOALS.md'), 'utf8'), /- \[\?\] Marketplace entry/)
})

test('in its own plugin folder with no cwd the story call asks for it and writes nothing', () => {
  const plugin = pluginFolder()
  const reply = call(plugin, { story: '1.1', status: 'done' })
  assert.match(reply.content[0]!.text, /^Pass cwd, the session's working folder/)
  assert.equal(reply.isError, true)
  assert.equal(existsSync(join(plugin, '.ai')), false)
})

test('a cwd that is not an absolute path to a folder is refused and nothing is written', () => {
  const project = folder(GOALS)
  for (const cwd of ['relative/path', join(project, 'missing'), 3]) {
    const reply = call(project, { story: '1.3', status: 'done', cwd })
    assert.equal(reply.isError, true, String(cwd))
    assert.match(reply.content[0]!.text, /cwd must be the absolute path of an existing folder/)
  }
  assert.equal(readFileSync(join(project, '.ai', 'GOALS.md'), 'utf8'), GOALS)
})

test('started as Codex starts it, from the bundle with the .mcp.json command, the server sets a box in the project named by cwd', () => {
  const project = folder(GOALS)
  const server = JSON.parse(readFileSync(join(bundle, '.mcp.json'), 'utf8')).mcpServers['task-compass']
  const input = [
    { jsonrpc: '2.0', id: 1, method: 'initialize', params: {} },
    { jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'story', arguments: { story: '1.3', status: 'done', cwd: project } } },
  ].map(line => JSON.stringify(line)).join('\n') + '\n'
  const env = { ...process.env }
  delete env.TASK_COMPASS_DIR
  const run = spawnSync(process.execPath, server.args, { cwd: join(bundle, server.cwd), input, encoding: 'utf8', env })
  const lines = run.stdout.trim().split('\n').map(line => JSON.parse(line))
  assert.match(lines[1].result.content[0].text, /Story 1\.3 "Marketplace entry" is now Done\./, run.stderr)
  assert.match(readFileSync(join(project, '.ai', 'GOALS.md'), 'utf8'), /- \[x\] Marketplace entry/)
})

test('tools/call story stamps the sprint\'s dates with today\'s UTC day (S019.T028)', () => {
  const today = new Date().toISOString().slice(0, 10)
  const dir = folder('## Sprint 1 — Ports\n- [ ] A\n- [ ] B\n')
  handle({ jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'story', arguments: { story: '1.1', status: 'in_progress' } } }, dir)
  assert.equal(readFileSync(join(dir, '.ai', 'GOALS.md'), 'utf8'), `## Sprint 1 — Ports\nDates: ${today} →\n- [>] A\n- [ ] B\n`)
  handle({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'story', arguments: { story: '1.1', status: 'done' } } }, dir)
  handle({ jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'story', arguments: { story: '1.2', status: 'done' } } }, dir)
  assert.equal(readFileSync(join(dir, '.ai', 'GOALS.md'), 'utf8'), `## Sprint 1 — Ports\nDates: ${today} → ${today}\n- [x] A\n- [x] B\n`)
})

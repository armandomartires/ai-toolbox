// node --test (Node 22 strips the types): project-workflow's Pi session
// extension (S019.T059, ADR-0077). The plumbing against a stub `pi` object and
// stub runners, then the real scripts in a scratch repository. Outside
// tests/validate.sh, like the OpenCode adapter's test; run with:
//   node --test skills/project-workflow/adapters/pi/session-model.test.ts
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { piSessionModel, runScript } from './session-model.ts'

const stub = (run: any) => {
  const handlers: Record<string, Function> = {}
  piSessionModel(run)({ on: (name: string, h: Function) => { handlers[name] = h } })
  return handlers
}
const ctx = { cwd: '/repo', sessionManager: { getSessionId: () => 'sid-1' } }
const user = { type: 'before_agent_start', messageType: 'user', prompt: 'hi' }
const custom = { type: 'before_agent_start', messageType: 'custom', message: {} }

test('start runs the start script once and the first user run gets its text once, hidden', async () => {
  const seen: [string, string][] = []
  const h = stub(async (script: string, stdin: string) => { seen.push([script, stdin]); return 'doctor.sh: ok\n' })
  await h.session_start({ type: 'session_start', reason: 'startup' }, ctx)
  assert.equal(seen.length, 1)
  assert.equal(seen[0][0], 'session-start.sh')
  assert.deepEqual(JSON.parse(seen[0][1]), { session_id: 'sid-1', cwd: '/repo', hook_event_name: 'SessionStart', source: 'startup' })
  const first = await h.before_agent_start(user, ctx)
  assert.deepEqual(first, { message: { customType: 'project-workflow-session', content: 'doctor.sh: ok', display: false } })
  assert.equal(await h.before_agent_start(user, ctx), undefined)
  assert.equal(seen.length, 1)
})

test('new, resume and fork start a run too; reload does not, and keeps what was injected', async () => {
  let calls = 0
  const h = stub(async () => { calls++; return 'text' })
  await h.session_start({ type: 'session_start', reason: 'reload' }, ctx)
  assert.equal(calls, 0)
  assert.equal(await h.before_agent_start(user, ctx), undefined)
  for (const reason of ['new', 'resume', 'fork']) await h.session_start({ type: 'session_start', reason }, ctx)
  assert.equal(calls, 3)
  await h.before_agent_start(user, ctx)
  await h.session_start({ type: 'session_start', reason: 'reload' }, ctx)
  assert.equal(await h.before_agent_start(user, ctx), undefined)
  assert.equal(calls, 3)
})

test('a run started by a custom message does not take the text; the next user run does', async () => {
  const h = stub(async () => 'text')
  await h.session_start({ type: 'session_start', reason: 'startup' }, ctx)
  assert.equal(await h.before_agent_start(custom, ctx), undefined)
  assert.equal((await h.before_agent_start(user, ctx)).message.content, 'text')
})

test('a failing runner, or an empty answer, injects nothing and throws nothing', async () => {
  const h = stub(async () => { throw new Error('boom') })
  await h.session_start({ type: 'session_start', reason: 'startup' }, ctx)
  assert.equal(await h.before_agent_start(user, ctx), undefined)
  const e = stub(async () => '  \n')
  await e.session_start({ type: 'session_start', reason: 'startup' }, ctx)
  assert.equal(await e.before_agent_start(user, ctx), undefined)
})

test('quit runs the end script, best effort; other shutdowns do not', async () => {
  const seen: [string, string][] = []
  const h = stub(async (script: string, stdin: string) => { seen.push([script, stdin]); return '' })
  for (const reason of ['reload', 'new', 'resume', 'fork']) await h.session_shutdown({ type: 'session_shutdown', reason }, ctx)
  assert.equal(seen.length, 0)
  await h.session_shutdown({ type: 'session_shutdown', reason: 'quit' }, ctx)
  assert.equal(seen.length, 1)
  assert.equal(seen[0][0], 'session-end.sh')
  assert.equal(JSON.parse(seen[0][1]).hook_event_name, 'SessionEnd')
  const bad = stub(async () => { throw new Error('boom') })
  await bad.session_shutdown({ type: 'session_shutdown', reason: 'quit' }, ctx)
})

test('the real start script: below the root its text leads with the stop instruction', async () => {
  const t = mkdtempSync(join(tmpdir(), 'pw-pi-'))
  try {
    const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1', HOME: t,
      REPO_HOME_BASES: join(t, 'work'), GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@t',
      GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@t' }
    const repo = join(t, 'work', 'grp', 'proj')
    mkdirSync(join(repo, '.ai', 'sessions'), { recursive: true })
    mkdirSync(join(repo, 'sub'))
    writeFileSync(join(repo, '.ai', 'sessions', '.gitkeep'), '')
    const git = (...a: string[]) => execFileSync('git', a, { cwd: repo, env, stdio: 'ignore' })
    git('init', '-q', '-b', 'main'); git('add', '-A'); git('commit', '-qm', 'i')
    git('remote', 'add', 'origin', 'https://forge.example.invalid/grp/proj.git')
    const saved = process.env
    process.env = env
    try {
      const h = stub(runScript)
      const c = { cwd: join(repo, 'sub'), sessionManager: { getSessionId: () => 's4' } }
      await h.session_start({ type: 'session_start', reason: 'startup' }, c)
      const out = (await h.before_agent_start(user, c))?.message?.content ?? ''
      assert.match(out.split('\n')[0], /must not go on/)
      assert.match(out, /STOP root/)
    } finally { process.env = saved }
  } finally { rmSync(t, { recursive: true, force: true }) }
})

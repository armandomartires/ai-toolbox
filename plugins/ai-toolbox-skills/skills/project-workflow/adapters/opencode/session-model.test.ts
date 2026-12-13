// node --test (Node 22 strips the types): project-workflow's OpenCode session
// plugin (S020.T009). The plumbing against a stub runner, then the real
// session-start.sh in a scratch repository. Outside tests/validate.sh, like
// the mod ports; run with:
//   node --test skills/project-workflow/adapters/opencode/session-model.test.ts
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { sessionModel, runStart } from './session-model.ts'

const created = (id: string, directory: string, parentID?: string) =>
  ({ event: { type: 'session.created', properties: { info: { id, directory, parentID } } } })
const system = async (hooks: any, sessionID?: string) => {
  const o = { system: ['base'] }
  await hooks['experimental.chat.system.transform']({ sessionID }, o)
  return o.system
}

test('session.created runs the start script once, with the session cwd, and its text joins that session only', async () => {
  const seen: string[] = []
  const hooks = await sessionModel(async (stdin) => { seen.push(stdin); return 'doctor.sh: ok for ' + JSON.parse(stdin).session_id + '\n' })({ directory: '/d' })
  await hooks.event(created('s1', '/repo'))
  assert.equal(seen.length, 1)
  assert.deepEqual(JSON.parse(seen[0]), { session_id: 's1', cwd: '/repo', hook_event_name: 'SessionStart', source: 'startup' })
  assert.deepEqual(await system(hooks, 's1'), ['base', 'doctor.sh: ok for s1'])
  assert.deepEqual(await system(hooks, 's1'), ['base', 'doctor.sh: ok for s1'])
  assert.deepEqual(await system(hooks, 's2'), ['base', 'doctor.sh: ok for s2'])
  assert.deepEqual(await system(hooks, undefined), ['base'])
  assert.equal(seen.length, 2)
})

test('a prompt built before session.created starts the run itself, once, in the plugin directory', async () => {
  const seen: string[] = []
  const hooks = await sessionModel(async (stdin) => { seen.push(stdin); return 'early' })({ directory: '/plugin-dir' })
  assert.deepEqual(await system(hooks, 's5'), ['base', 'early'])
  await hooks.event(created('s5', '/repo'))
  assert.deepEqual(await system(hooks, 's5'), ['base', 'early'])
  assert.equal(seen.length, 1)
  assert.equal(JSON.parse(seen[0]).cwd, '/plugin-dir')
})

test('a subagent session, another event, or an empty answer adds nothing', async () => {
  let calls = 0
  const hooks = await sessionModel(async () => { calls++; return '' })({ directory: '/d' })
  await hooks.event(created('child', '/repo', 'parent'))
  await hooks.event({ event: { type: 'session.idle', properties: {} } })
  assert.deepEqual(await system(hooks, 'child'), ['base'])
  assert.equal(calls, 0)
  await hooks.event(created('s3', '/repo'))
  assert.equal(calls, 1)
  assert.deepEqual(await system(hooks, 's3'), ['base'])
})

test('the real start script: below the root its text leads with the stop instruction', async () => {
  const t = mkdtempSync(join(tmpdir(), 'pw-oc-'))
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
      const hooks = await sessionModel(runStart)({ directory: repo })
      await hooks.event(created('s4', join(repo, 'sub')))
      const out = (await system(hooks, 's4'))[1] ?? ''
      assert.match(out.split('\n')[0], /must not go on/)
      assert.match(out, /STOP root/)
    } finally { process.env = saved }
  } finally { rmSync(t, { recursive: true, force: true }) }
})

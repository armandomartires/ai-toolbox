// Preview scene (scripts/preview-mods.py): the Switchboard pane with Mods and Skills
// grouped by topic, seeded through the same engine hooks the tests use. Not a test:
// the script runs this file as one in a scratch copy.
import { mock, test } from 'claude-code/testing'
import type { EngineInterface, On } from 'claude-code'

import { REQUEST } from './request'
import { runScenes, type Scene } from './scene-kit'

const populate = async ($: EngineInterface, on: On) => {
  mock.store(on)
  on('command.register', (_, e) => ({ value: { command: e.name } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.invalidate', () => ({ value: undefined }))
  on('session.root', () => ({ value: '/p' }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.list', () => ({ value: [{ name: 'mcp__figma__get_screenshot', description: 'x', mcp: true }, { name: 'mcp__claude_ai_Gmail__search', description: 'x', mcp: true }] }))
  on('session.usage', () => ({
    value: { context: { breakdown: { skills: { skillFrontmatter: ['legal:brief', 'legal:review-contract', 'sales:call-prep', 'sales:forecast', 'loop', 'review'].map(name => ({ name })), }, mcpTools: [] } } } as never,
  }))
  // The plugin folders: the four repo mods load from the checkout at /p (mods/<name>/claude), my-experiment from a
  // folder of its own. Each declares its topic (my-experiment none: OTHER) and the version the session loads.
  const files: Record<string, string> = {}
  const dirs: string[] = []
  for (const [name, category, version] of [['switchboard', 'configuration', '0.8.0'], ['agent-watch', 'observability', '0.12.1'], ['task-compass', 'planning', '1.0.0'], ['task-orchestrator', 'orchestration', '0.4.0'], ['my-experiment', '', '']]) {
    const dir = name === 'my-experiment' ? `/mods/${name}` : `/p/mods/${name}/claude`
    dirs.push(dir)
    files[`${dir}/.claude-plugin/plugin.json`] = JSON.stringify({ name, ...(category ? { category } : {}), ...(version ? { version } : {}) })
    files[`${dir}/hooks/hooks.json`] = '{}'
  }
  files['/p/mods/_template/claude/.claude-plugin/plugin.json'] = '{"name":"template","version":"0.1.0"}'
  mock.env(on, { CLAUDE_CODE_PLUGIN_DIRS: dirs.join(':') })
  // The Windows CLI hands a path over as `C:\mods\...`; the fixtures are POSIX.
  const posix = (path: string) => path.replace(/^[A-Za-z]:/, '').replaceAll(String.fromCharCode(92), '/')
  on('fs.exists', (_, e) => ({ value: posix(e.path) in files }))
  on('fs.read', (_, e) => (posix(e.path) in files ? { value: files[posix(e.path)] as string } : { deny: 'ENOENT' }))
  on('fs.list', (_, e) => ({ value: posix(e.path) === '/p/mods' ? ['_template', 'switchboard', 'agent-watch', 'task-compass', 'task-orchestrator'].map(name => ({ name, kind: 'dir' as const, size: 0, mtimeMs: 0, isLink: false })) : [] }))
  await $.session.start({ cwd: '/p', surface: 'desktop', isInteractive: true })
  // The Versions section: once the session has loaded agent-watch 0.12.1, the checkout's manifest moves on to 0.13.1,
  // so its row is stale; the other three stay level with what loaded.
  files['/p/mods/agent-watch/claude/.claude-plugin/plugin.json'] = JSON.stringify({ name: 'agent-watch', category: 'observability', version: '0.13.1' })
  await $.command.run({ command: 'switchboard', args: 'off mod agent-watch' } as never)
  await $.command.run({ command: 'switchboard', args: 'off skill sales:forecast' } as never)
  await $.command.run({ command: 'switchboard', args: 'list' } as never)
}

/**
 * The same pane after the presses under test (TASK-0257): SKILLS opened from its header, and the LEGAL topic folded
 * and opened again from its own; SALES left folded, so both glyphs show. The state outlives the mount that pressed.
 */
const populateOpen = async ($: EngineInterface, on: On) => {
  await populate($, on)
  const props = { title: 'Switchboard', isFocused: false, bodyColumns: 70, placement: 'dock', scroll: { offset: 0, bodyRows: 70 }, view: {} }
  const ui = await ($ as unknown as { ui: { mount: (e: unknown) => Promise<{ press: (q: { key: string }) => Promise<unknown>; unmount: () => Promise<unknown> }> } }).ui.mount({ plugin: 'switchboard', component: 'Pane', requestId: 'switchboard', surface: 'desktop', props })
  for (const key of ['section-skill', 'group-skill:legal', 'group-skill:legal', 'group-skill:sales']) await ui.press({ key })
  await ui.unmount()
}

const scenes: Record<string, Scene> = {
  'Switchboard pane': { requestId: 'switchboard', title: 'Switchboard', sizes: [[70, 50], [48, 50]], surfaces: ['desktop', 'terminal'], populate },
  'Switchboard pane, SKILLS open': { requestId: 'switchboard', title: 'Switchboard', sizes: [[70, 70]], surfaces: ['desktop', 'terminal'], populate: populateOpen },
}

runScenes(test, 'switchboard', scenes, REQUEST)

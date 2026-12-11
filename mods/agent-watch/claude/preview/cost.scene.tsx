// Preview scenes (scripts/preview-mods.py, preview/scene-kit.ts): the Sessions panel
// with priced turns (S019.T023): the COST block, and from 81 and 90 columns the COST and
// MODEL columns. Apart from sessions.scene.tsx so each file's report stays whole.
import { test } from 'claude-code/testing'

import { TOKENS } from '../hooks/sigma'
import { orchestrator, priced } from './fixtures'
import { REQUEST } from './request'
import { runScenes, type Scene } from './scene-kit'

const scenes: Record<string, Scene> = {
  'Agents pane, priced': { requestId: 'agent-watch', title: 'Agents', sizes: [[120, 48], [84, 40]], surfaces: ['desktop', 'terminal'], populate: priced },
}

runScenes(test, 'agent-watch', scenes, REQUEST, { plugins: [{ name: 'task-orchestrator', register: orchestrator }] }, TOKENS)

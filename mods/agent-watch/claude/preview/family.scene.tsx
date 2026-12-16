// Preview scenes (scripts/preview-mods.py, preview/scene-kit.ts): the Sessions panel of a
// session that started others (ADR-0076): the owner's tree of 2026-12-16, a session, two
// it started, three below those and one below those, each inside its parent's slice.
// Apart from sessions.scene.tsx so each file's report stays whole.
import { test } from 'claude-code/testing'

import { orchestrator, populateFamily } from './fixtures'
import { REQUEST } from './request'
import { runScenes, type Scene } from './scene-kit'

const scenes: Record<string, Scene> = {
  'Agents pane, family': { requestId: 'agent-watch', title: 'Agents', sizes: [[120, 48], [84, 40]], surfaces: ['desktop', 'terminal'], populate: populateFamily },
}

runScenes(test, 'agent-watch', scenes, REQUEST, { plugins: [{ name: 'task-orchestrator', register: orchestrator }] })

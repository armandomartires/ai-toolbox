// Preview scenes (scripts/preview-mods.py, preview/scene-kit.ts): the Sessions panel
// in this mod's own pane. Not a test: the script runs this file as one in a scratch
// copy of the mod. The priced scene is cost.scene.tsx and Compass's pane compass.scene.tsx:
// one file's drawings all come back in one report, and with all three scenes in one
// file (0.14.0) the run ended without a report.
import { test } from 'claude-code/testing'

import { TOKENS } from '../hooks/sigma'
import { orchestrator, populate } from './fixtures'
import { REQUEST } from './request'
import { runScenes, type Scene } from './scene-kit'

// task-orchestrator's ledger and the populated session are ./fixtures, the tests' own.
const scenes: Record<string, Scene> = {
  'Agents pane': { requestId: 'agent-watch', title: 'Agents', sizes: [[80, 40], [120, 40], [60, 24]], surfaces: ['desktop', 'terminal'], populate },
}

runScenes(test, 'agent-watch', scenes, REQUEST, { plugins: [{ name: 'task-orchestrator', register: orchestrator }] }, TOKENS)

import { expect, test } from 'claude-code/testing'
import { engine } from '../preview/fixtures'

// S019.T034: the engine passes the model only the first 4096 characters of a tool's
// description. On this repo's board the story tool's was 5503, so the end of the
// board, the backlog sprint among it, never reached the model.

const DESCRIBE = {
  tool: 'mcp__task-compass__story',
  description: '',
  provider: { plugin: 'task-compass', tier: 'user' },
} as const

const title = (n: number) => `Story number ${n} with a title long enough to count, as real ones are`

/** 24 done sprints, an open sprint of 40 stories (3 not done), and a last sprint, the backlog. */
const BIG = [
  '# Project',
  '',
  ...Array.from({ length: 24 }, (_, i) => [`## Sprint ${i + 1} — Done sprint number ${i + 1}`, `- [x] ${title(1)}`, `- [x] ${title(2)}`, '']).flat(),
  '## Sprint 25 — The open sprint',
  ...Array.from({ length: 37 }, (_, i) => `- [x] ${title(i + 1)}`),
  '- [?] The story still in review',
  '- [>] The story in progress',
  '- [ ] The story still to do',
  '',
  '## Sprint 26 — Backlog',
  '- [ ] The backlog item at the very end',
  '',
].join('\n')

const SMALL = `# Project

## Sprint 1 — Setup
- [x] Scaffold the mod

## Sprint 2 — Timeline
- [>] Draw the rails
- [ ] Draw the cards
`

test('a board too long for the model is described in 4096 characters, keeping what is not done and the last sprint', async ($, on) => {
  engine(on, BIG)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const { description } = await $.tool.describe(DESCRIBE)
  expect(description.length).toBeLessThanOrEqual(4096)
  // The instructions come first and stay whole.
  expect(description).toContain('Update the person\'s sprint board')
  expect(description).toContain('details indented under it.')
  // Every sprint is still named, the open sprint's unfinished stories and the last sprint included.
  // Done sprints in a row fold into one line that still names their range.
  expect(description).toContain('\nSprints 1–24 [done]\n')
  // The open sprint's done stories fold into a count; the rest keep their lines.
  expect(description).toContain('37 done, not listed')
  expect(description).toContain('The story still in review')
  expect(description).toContain('The story in progress')
  expect(description).toContain('The story still to do')
  expect(description).toContain('Sprint 26 — Backlog [To do]')
  expect(description).toContain('The backlog item at the very end')
})

test('a board that fits is described in full, every done sprint and story on its own line', async ($, on) => {
  engine(on, SMALL)
  await $.session.start({ cwd: '/p', surface: 'terminal', isInteractive: true })
  const { description } = await $.tool.describe(DESCRIBE)
  expect(description.endsWith('The board:\nSprint 1 Sprint 1 — Setup [done]\nSprint 2 Sprint 2 — Timeline [In progress]\n  2.1 Draw the rails [In progress]\n  2.2 Draw the cards [To do]')).toBe(true)
})

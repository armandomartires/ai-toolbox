/**
 * The GOALS.md board, harness-neutral (ADR-0054 clause 4): parse the sprints
 * and stories, change a story's checkbox, pick the current sprint, find the
 * project folder that holds the board. Pure TypeScript that imports nothing,
 * so a harness that needs it carries a byte-identical copy (check-mods.py
 * rule 10): claude/hooks/board.ts, opencode/board.ts, codex/scripts/board.ts.
 * Change it here, then copy it.
 */

/** The six board statuses a sprint, a story or a live task can be in. */
export type Status = 'backlog' | 'todo' | 'in_progress' | 'review' | 'blocked' | 'done'

/** One story of a sprint: a top-level list item under the sprint's heading. */
export type Story = {
  /** `<sprint>.<story>`, both 1-based in file order: `3.2`. */
  id: string
  title: string
  status: Status
  /** The indented lines under the item. */
  details: string[]
  /** 0-based line of the item in GOALS.md; for a `.ai/` brief, of its status. */
  line: number
}

/** One `##` section of GOALS.md; the same shape as claude/types/index.d.ts's Sprint. */
export type Sprint = {
  n: number
  title: string
  goal: string
  dates: string
  /** From a `Status:` line, else derived from the stories. */
  status: Status
  stories: Story[]
  /** How a board names it, `S087`; `S<n>` when absent. */
  label?: string
  /** A `.ai/` sprint the roadmap marks open and that has a task not done. */
  isOpen?: boolean
  /** How many of its stories carry a status the board does not know. */
  unknown?: number
}

/** The checkbox character each status writes in GOALS.md; null for a plain item (backlog). */
export const MARKER: Record<Status, string | null> = {
  backlog: null,
  todo: ' ',
  in_progress: '>',
  review: '?',
  blocked: '!',
  done: 'x',
}

/** The statuses in board order. */
export const STATUSES = Object.keys(MARKER) as Status[]

const MARKERS: Record<string, Status> = {
  ' ': 'todo',
  '>': 'in_progress',
  '~': 'in_progress',
  '?': 'review',
  '!': 'blocked',
  x: 'done',
  X: 'done',
}

const ITEM = /^([-*+]|\d+[.)])\s+(?:\[(.)\]\s+)?(.*)$/
const SPRINT_HEADING = /^##\s+(.+)$/
const FIELD = /^(goal|dates?|status)\s*:\s*(.+)$/i
const BULLET = /^(?:[-*+]|\d+[.)])\s+/

const clean = (text: string) =>
  text.replace(/\*\*|__|`/g, '').replace(/\s+/g, ' ').trim()

/** A status from words people write: "in progress", "Done", "blocked". */
export const statusFromWords = (text: string): Status | undefined => {
  const words = text.toLowerCase().replace(/[\s_-]+/g, ' ').trim()
  if (/^(done|complete|completed|closed|finished|resolved|cancelled|canceled)$/.test(words)) return 'done'
  if (/^(in progress|active|current|doing|started|wip)$/.test(words)) return 'in_progress'
  if (/^(in review|review|reviewing)$/.test(words)) return 'review'
  if (/^blocked$/.test(words)) return 'blocked'
  if (/^(to do|todo|planned|ready|not started)$/.test(words)) return 'todo'
  if (/^backlog$/.test(words)) return 'backlog'

  return undefined
}

/** A sprint with no `Status:` line takes its status from its stories. */
export const deriveStatus = (stories: Story[]): Status => {
  if (stories.length === 0) return 'todo'
  const has = (status: Status) => stories.some(story => story.status === status)
  if (stories.every(story => story.status === 'done')) return 'done'
  if (has('in_progress')) return 'in_progress'
  if (has('review')) return 'review'
  if (has('blocked')) return 'blocked'
  if (has('done')) return 'in_progress'
  if (stories.every(story => story.status === 'backlog')) return 'backlog'

  return 'todo'
}

/**
 * Each `## ` heading of GOALS.md is a sprint; its top-level list items are its
 * stories, their checkbox the status (a plain item is backlog), and the
 * indented lines under one its details. A file with no `## ` heading is one
 * sprint, "Goals".
 */
export const parseSprints = (markdown: string): Sprint[] => {
  const sprints: Sprint[] = []
  const explicit = new Map<number, Status>()
  let sprint: Sprint | undefined
  let story: Story | undefined
  let isInComment = false

  const open = (title: string) => {
    sprint = { n: sprints.length + 1, title, goal: '', dates: '', status: 'todo', stories: [] }
    sprints.push(sprint)
    story = undefined
    return sprint
  }

  markdown.split(/\r?\n/).forEach((raw, i) => {
    const line = raw.trimEnd()
    if (isInComment) {
      if (line.includes('-->')) isInComment = false
      return
    }
    if (line.trimStart().startsWith('<!--')) {
      isInComment = !line.includes('-->')
      return
    }
    const heading = SPRINT_HEADING.exec(line)
    if (heading?.[1]) {
      open(clean(heading[1]))
      return
    }
    if (/^#\s/.test(line)) {
      story = undefined
      return
    }
    if (line.trim() === '') return

    const item = ITEM.exec(line)
    if (item) {
      const into = sprint ?? open('Goals')
      const marker = item[2]
      story = {
        id: `${into.n}.${into.stories.length + 1}`,
        title: clean(item[3] ?? ''),
        status: marker === undefined ? 'backlog' : MARKERS[marker] ?? 'todo',
        details: [],
        line: i,
      }
      into.stories.push(story)
      return
    }
    if (/^\s/.test(raw) && story) {
      story.details.push(clean(line.trim().replace(BULLET, '')))
      return
    }
    if (!sprint) return

    const field = FIELD.exec(line.trim())
    if (field?.[1] && field[2]) {
      const name = field[1].toLowerCase()
      if (name === 'goal') sprint.goal = clean(field[2])
      else if (name.startsWith('date')) sprint.dates = clean(field[2])
      else {
        const status = statusFromWords(field[2])
        if (status) explicit.set(sprint.n, status)
      }
      return
    }
    if (!sprint.goal && sprint.stories.length === 0) sprint.goal = clean(line)
  })

  return sprints.map(one => ({
    ...one,
    status: explicit.get(one.n) ?? deriveStatus(one.stories),
  }))
}

const DATE = '\\d{4}-\\d{2}-\\d{2}'
const DATES_GRAMMAR = new RegExp(`^(${DATE})\\s*(?:→|->|[–—-])\\s*(${DATE}|\\(open\\))?$`, 'i')
const ISO_DAY = new RegExp(`^${DATE}$`)

/**
 * A sprint's `Dates:` text in the grammar the stamping knows (the pane reads
 * more forms, `to` and a lone date, in rails.ts; a line stamping does not
 * know is left as written, the safe side):
 * `2026-11-02 → 2026-11-13` (arrow, `->` or a dash), or a start with an arrow
 * and nothing after it, or `(open)`, which has not ended. Anything else, a
 * lone date included, is free text: undefined.
 */
export const parseDates = (text: string): { start: string; end?: string } | undefined => {
  const m = DATES_GRAMMAR.exec(text.trim())
  if (!m?.[1]) return undefined

  return m[2] && /^\d/.test(m[2]) ? { start: m[1], end: m[2] } : { start: m[1] }
}

const datesText = (start: string, end: string | undefined) => (end ? `${start} → ${end}` : `${start} →`)

/** Where each sprint's heading, its `Goal:` line and its `Dates:` line sit (0-based; -1 for none), read as parseSprints reads. */
const sprintLines = (markdown: string) => {
  const found: { heading: number; goal: number; dates: number }[] = []
  let story = false
  let isInComment = false
  markdown.split(/\r?\n/).forEach((raw, i) => {
    const line = raw.trimEnd()
    if (isInComment) {
      if (line.includes('-->')) isInComment = false
      return
    }
    if (line.trimStart().startsWith('<!--')) {
      isInComment = !line.includes('-->')
      return
    }
    if (SPRINT_HEADING.test(line)) {
      found.push({ heading: i, goal: -1, dates: -1 })
      story = false
      return
    }
    if (/^#\s/.test(line)) {
      story = false
      return
    }
    if (line.trim() === '') return
    if (ITEM.test(line)) {
      if (found.length === 0) found.push({ heading: -1, goal: -1, dates: -1 })
      story = true
      return
    }
    if (/^\s/.test(raw) && story) return
    const here = found.at(-1)
    const field = FIELD.exec(line.trim())
    if (!here || !field?.[1]) return
    const name = field[1].toLowerCase()
    if (name === 'goal') here.goal = i
    else if (name.startsWith('date')) here.dates = i
  })

  return found
}

/**
 * GOALS.md with one story's checkbox changed; undefined when no such story.
 * Given `today` (`YYYY-MM-DD`, the caller's UTC day: core has no clock), it
 * also keeps the sprint's `Dates:` line: the first story moved off to-do sets
 * the start, the last story done sets the completion date, and reopening a
 * story of a sprint that was complete clears it (a planned end date on a
 * sprint still under way is left as written). A sprint with no `Dates:` line gets
 * one under its heading; a line that is free text is left as written.
 */
export const setStoryStatus = (
  markdown: string,
  id: string,
  status: Status,
  today?: string,
): string | undefined => {
  const before = parseSprints(markdown)
  const story = before
    .flatMap(sprint => sprint.stories)
    .find(one => one.id === id)
  if (!story) return undefined

  const eol = markdown.includes('\r\n') ? '\r\n' : '\n'
  const lines = markdown.split(/\r?\n/)
  const item = ITEM.exec(lines[story.line] ?? '')
  if (!item) return undefined
  const marker = MARKER[status]
  lines[story.line] = `${item[1]} ${marker === null ? '' : `[${marker}] `}${item[3] ?? ''}`

  if (today !== undefined && ISO_DAY.test(today) && story.status !== status) {
    const n = Number(id.split('.')[0])
    const sprint = before.find(one => one.n === n)
    const at = sprintLines(markdown)[n - 1]
    const known = sprint && sprint.dates !== '' ? parseDates(sprint.dates) : {}
    if (sprint && at && at.heading >= 0 && known) {
      let { start, end } = known as { start?: string; end?: string }
      const stories = sprint.stories.map(one => (one.id === id ? status : one.status))
      if (!start && ['in_progress', 'review', 'blocked', 'done'].includes(status)) start = today
      if (stories.every(one => one === 'done')) {
        end = today
        start ??= today
      } else if (sprint.stories.length > 0 && sprint.stories.every(one => one.status === 'done')) end = undefined
      if (start && (start !== known.start || end !== known.end)) {
        const text = datesText(start, end)
        if (at.dates >= 0) lines[at.dates] = (lines[at.dates] ?? '').replace(/^(\s*[^:]*:\s*).*$/, (_, head: string) => head + text)
        else lines.splice(at.goal === at.heading + 1 ? at.goal + 1 : at.heading + 1, 0, `Dates: ${text}`)
      }
    }
  }

  return lines.join(eol)
}

/** The folder a board lives in, by default (project-workflow's layout root). */
export const BOARD_FOLDER = '.ai'

/** A folder's name or path without its trailing separators, a root (`/`, `C:\`) kept whole. */
const trimFolder = (dir: string) => (/^([a-z]:)?[\\/]+$/i.test(dir) ? dir : dir.replace(/[\\/]+$/, ''))

/** The folder above `dir`; undefined at a root (`/`, `C:\`, `\\host\share`). */
const parentOf = (dir: string): string | undefined => {
  const path = trimFolder(dir)
  const cut = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'))
  if (cut < 0 || cut === path.length - 1) return undefined
  const head = path.slice(0, cut)
  if (head === '') return path.slice(0, 1)
  if (/^[a-z]:$/i.test(head)) return `${head}${path[cut]}`
  if (/^[\\/]{2}[^\\/]+$/.test(head)) return undefined

  return head
}

/** `dir` and each folder above it, nearest first, in `dir`'s own separators. */
export const foldersUp = (dir: string): string[] => {
  const folders: string[] = []
  for (let at: string | undefined = trimFolder(dir); at !== undefined; at = parentOf(at)) folders.push(at)

  return folders
}

/**
 * The folders a session standing in `start` may keep its board in, nearest
 * first. Inside a `.ai/` they begin above the outermost `.ai`, so a board is
 * never looked for, or started, inside one: a session whose shell stood in
 * `<project>/.ai` once wrote `<project>/.ai/.ai/GOALS.md` (S019.T002).
 */
export const boardFolders = (start: string): string[] => {
  const up = foldersUp(start)
  const name = (dir: string) => dir.split(/[\\/]/).pop()?.toLowerCase()
  const outermost = up.reduce((found, dir, i) => (name(dir) === BOARD_FOLDER ? i : found), -1)

  return outermost < 0 ? up : up.slice(outermost + 1)
}

/**
 * The project folder whose board a session standing in `start` means: of
 * `boardFolders(start)`, the first `hasBoard` accepts, looking no higher than
 * the first `isTop` accepts (a repository's top); else the first of them.
 */
export const projectFolder = (
  start: string,
  hasBoard: (dir: string) => boolean,
  isTop: (dir: string) => boolean = () => false,
): string => {
  const folders = boardFolders(start)
  for (const dir of folders) {
    if (hasBoard(dir)) return dir
    if (isTop(dir)) break
  }

  return folders[0] ?? start
}

/** The sprint the team is in: the first under way, else the first not done. */
export const currentSprint = (sprints: Sprint[]): number => {
  const active = sprints.findIndex(
    sprint => sprint.status === 'in_progress' || sprint.status === 'review',
  )
  if (active >= 0) return active
  const open = sprints.findIndex(sprint => sprint.status !== 'done' && sprint.status !== 'backlog')
  if (open >= 0) return open

  return Math.max(0, sprints.length - 1)
}

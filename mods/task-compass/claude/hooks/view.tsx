import { atom, read, update } from 'claude-code'
import type { EngineInterface, On, RenderInput } from 'claude-code'

import type { ForgeCard, Sprint, Status } from '../types'
import { fit, STATUS, STATUSES } from './model'
import { boardTitle, cardHeight, carousel, columnRows, COLUMN_MIN, drawnRows, focusOf, isRailRow, RAIL_GUTTER, sprintLabel } from './rails'
import type { Card, Row } from './rails'
import type { Role } from './design'
import { CONTROL, heldOf, keyOf, kit, paint, PEAK, recall, resizeAnswer } from './design'

// The same $.state values register.tsx writes: the engine lists a module's
// reads and writes from atoms declared in that file.
const sprints = atom({ plugin: 'task-compass', key: 'sprints' } as const, [])
const focus = atom({ plugin: 'task-compass', key: 'focus' } as const, null)
const tasks = atom({ plugin: 'task-compass', key: 'tasks' } as const, [])
const now = atom({ plugin: 'task-compass', key: 'now' } as const, 0)
const goalsPath = atom({ plugin: 'task-compass', key: 'goalsPath' } as const, '')
const openCard = atom({ plugin: 'task-compass', key: 'openCard' } as const, null)
const railStart = atom({ plugin: 'task-compass', key: 'railStart' } as const, null)
const source = atom({ plugin: 'task-compass', key: 'source' } as const, 'goals')
const forge = atom({ plugin: 'task-compass', key: 'forge' } as const, null)
// The person's choice per sprint number: true folded to its header, progress and toggle, false open. A sprint with no choice
// follows its default, done folded and any other open, so a choice outlives a change of the sprint's status (S019.T028).
// A new key: the list the earlier `foldedSprints` kept is not a choice.
const sprintFolds = atom({ plugin: 'task-compass', key: 'sprintFolds' } as const, {})
// The rows the person dragged this mod's panels to (ADR-0053), read with `heldOf`, written by `resizeAnswer`.
const panelRows = atom({ plugin: 'task-compass', key: 'panelRows' } as const, {})
export const PANE = 'task-compass'
const GOALS_FILE = 'GOALS.md'
/** The cells a bracketed panel's border and padding take across: two each side. */
const FRAME_COLS = 4
/**
 * The rows the board's own parts take around its columns, six plus the legend's rows (`legendRows`, one on a
 * wide pane): the title bar (1) and its rule (1), the frame above and below (2), the carousel's header (1) and
 * the legend's `marginTop` (1). The columns get what is left of the pane (`room`), and fold their done
 * stories into one dot past it; a pane shorter than this plus `BOARD_FLOOR` scrolls.
 */
const BOARD_CHROME_ROWS = 6
const BOARD_FLOOR = 6
/** The resize handle's `Client` key on the Sprints panel's bottom edge: what `ui.message` names when it posts. */
export const SPRINTS_HANDLE = 'sprints-handle'
/** The Sprints body's rows beside its columns and its legend: the carousel header and the legend's margin. */
const BODY_EXTRA_ROWS = 2
/** The legend's columnGap, in cells. */
const LEGEND_GAP = 2
/**
 * The status legend laid out in rows at a frame inner width: its items placed left to right with `LEGEND_GAP`
 * between, an item that does not fit starting the next row. An item is its glyph, a space and its upper-cased
 * label; on a desktop the version (`COMPASS <version>`) is a last item (`'version'`). The board draws these rows
 * itself, one Box each, rather than leaving the wrapping to a surface that can wrap differently from this count.
 */
export const legendLayout = (innerCols: number, withVersion: boolean) => {
  const items: { width: number; status?: (typeof STATUSES)[number] }[] = [
    ...STATUSES.map(status => ({ width: 2 + STATUS[status].label.length, status })),
    ...(withVersion ? [{ width: `COMPASS ${VERSION}`.length }] : []),
  ]
  const rows: (typeof items)[] = [[]]
  let used = 0
  for (const item of items) {
    if (used > 0 && used + LEGEND_GAP + item.width > innerCols) {
      rows.push([])
      used = 0
    }
    rows[rows.length - 1]!.push(item)
    used += (used > 0 ? LEGEND_GAP : 0) + item.width
  }

  return rows
}
/** The rows the status legend takes at a frame inner width: `legendLayout`'s length, at least 1. */
export const legendRows = (innerCols: number, withVersion: boolean) => legendLayout(innerCols, withVersion).length
/** The Plan panel's handle, under a forge project's state card. */
export const PLAN_HANDLE = 'plan-handle'
/** The fewest rows a drag holds the Plan body at. */
const PLAN_FLOOR = 6
/** Each of this pane's handles with the fewest rows a drag holds its panel's body at. */
// The Sprints floor here is for one legend row: `ui.message` carries no pane width, so the hook cannot know how many rows the legend wraps to.
// The render raises it by the legend's extra rows (`sprintsMin`) for the handle, and clamps a held height to it, so the legend is never cut.
const MINS = { [SPRINTS_HANDLE]: BOARD_FLOOR + BODY_EXTRA_ROWS + 1, [PLAN_HANDLE]: PLAN_FLOOR }

/**
 * What a forge card says when it has no state to show: the plan file is
 * missing, or is not the forge variant. Undefined when there is a state.
 */
export const planNote = (card: ForgeCard): string | undefined => {
  const forgeName = `${card.tracker} ${card.path}`
  if (card.isMissing) {
    return `No 20.PLAN.md in ${card.where}: on a forge tracker this file holds the project's state (project-workflow templates/forge/20.PLAN.md); the board is on ${forgeName}.`
  }
  if (!card.hasSections) {
    return `${card.where} is not the forge variant of 20.PLAN.md (project-workflow templates/forge/20.PLAN.md); the board is on ${forgeName}.`
  }

  return undefined
}

/** What `/compass` answers; what `/goals` answers, a sprint per row. */
export type CompassOutput = { isPlaced: boolean; sprints: number; stories: number }
export type GoalsOutput = {
  from: string
  sprints: { label: string; title: string; status: Status; done: number; total: number; isCurrent: boolean }[]
}

/** A sprint as `/goals` draws it. */
export const goalsRow = (sprint: Sprint, isCurrent: boolean): GoalsOutput['sprints'][number] => ({
  label: sprintLabel(sprint),
  title: sprint.title,
  status: sprint.status,
  done: sprint.stories.filter(story => story.status === 'done').length,
  total: sprint.stories.length,
  isCurrent,
})

/** The sprints `/goals` draws: the last ones, the current one included. */
const GOALS_SHOWN = 8

/** The role of a row's name: its own where it has one, else primary for the focus, label for a finished or parked one, body for the rest. */
const nameRole = (row: { textRole?: Role; bold?: boolean; dim?: boolean }): Role => row.textRole ?? (row.bold ? 'primary' : row.dim ? 'label' : 'body')

/**
 * `/compass` and `/goals` as panels; none for a row this
 * session did not answer (a resume, a reload), which the engine draws as
 * text. Declarations: the engine follows `$` past an import only into one.
 */
export function renderOutput($: EngineInterface, e: RenderInput<'CommandOutput'>) {
  if (e.props.isErrored) return undefined
  const kept = recall<CompassOutput | GoalsOutput>(e.props.text)
  if (kept === undefined) return undefined
  const ui = $.ui.resolve(e)
  const { Box, Text } = ui
  const { label, meter, panel, value } = kit(ui, e.surface)
  const width = Math.min(72, e.viewport?.columns ?? 72)

  if ('isPlaced' in kept) {
    return panel(
      { title: 'Compass', code: kept.isPlaced ? 'pane open' : 'no pane here', width },
      <Box flexDirection="row" columnGap={2}>
        {label('Sprints')}
        {value(String(kept.sprints))}
        {label('Stories')}
        {value(String(kept.stories))}
      </Box>,
    )
  }
  const shown = kept.sprints.slice(-GOALS_SHOWN)
  return panel(
    { title: 'Goals', code: `${kept.sprints.length} sprints`, width },
    <Box flexDirection="column">
      <Text {...paint('label')} size="caption" wrap="truncate-end">{kept.from}</Text>
      {kept.sprints.length > shown.length && label(`${kept.sprints.length - shown.length} earlier not shown`)}
      {shown.map(one => (
        <Box flexDirection="row" columnGap={1}>
          <Box flexShrink={0}>
            <Text {...paint(one.isCurrent ? 'primary' : STATUS[one.status].role)}>{one.isCurrent ? '◉' : STATUS[one.status].glyph}</Text>
          </Box>
          <Box flexShrink={0} width={6}>
            {label(one.label)}
          </Box>
          <Box flexGrow={1} flexShrink={1}>
            <Text {...paint(one.isCurrent ? 'primary' : 'body')} wrap="truncate-end">{one.title}</Text>
          </Box>
          {meter(one.done, one.total, 5)}
          {value(`${one.done}/${one.total}`)}
        </Box>
      ))}
    </Box>,
  )
}

// What the pane beneath this hook last said, so a live failure leaves one debug-log line (ADR-0048, clause 3) and a redraw adds none.
let lastBelow = ''
const noteBelow = ($: EngineInterface, said: string) => {
  if (said === lastBelow) return
  lastBelow = said
  $.ui.log(`task-compass: next(e) ${said}`, { to: 'debug' })
}

/**
 * Core's own drawing of a component, `{ type: 'engine', ref }`: what `next(e)` resolves to for the innermost hook when no plugin below drew the pane (the engine's types: core is the last hook). Embedded in a tree it nests the engine's frame in the pane's body or fails the tree whole, and the engine then draws its own pane over the board (ADR-0048, clause 3), so it is never embedded.
 */
const isEngineElement = (value: unknown) => typeof value === 'object' && value !== null && (value as { type?: unknown }).type === 'engine'

/** `3 rows under Sprint history …` as the short caption `3 rows skipped`. */
const skippedOf = (note: string) => `${/^\d+ rows?/.exec(note)?.[0] ?? 'some rows'} skipped`

/** This mod's version, bumped with plugin.json's (the test kit cannot read a .json): a desktop prints it after the legend, so the person sees which copy draws the board. */
export const VERSION = '0.15.3'

/**
 * A forge project's state card, read from its `20.PLAN.md`: the Plan panel
 * with its own resize handle. A card with no state, or an invalid
 * `tracker.conf`, draws its words as the layout error is drawn. Nothing here
 * has a press that writes.
 */
const planPanel = (ui: Parameters<typeof kit>[0], surface: Parameters<typeof kit>[1], card: ForgeCard, cols: number, held: number | undefined) => {
  const { Box, Text } = ui
  const { label, panel } = kit(ui, surface)
  const note = card.error ? card.where : planNote(card)
  const row = (name: string, text: string, key: string) => (
    <Box key={key} flexDirection="row" columnGap={1}>
      <Box flexShrink={0}>{label(name)}</Box>
      <Text {...paint('body')} wrap="truncate-end">{text}</Text>
    </Box>
  )
  const lines = (name: string, body: string[]) =>
    body.length === 0
      ? []
      : [
          <Box key={`${name}-head`}>{label(name)}</Box>,
          ...body.map((line, i) => (
            <Text key={`${name}-${i}`} {...paint('body')} wrap="truncate-end">{line}</Text>
          )),
        ]
  // The history line that names the tag, with the tag picked out in the accent role.
  const history = card.history.map((line, i) => {
    const at = card.tag ? line.indexOf(`tag \`${card.tag}\``) : -1
    if (!card.tag || at < 0) return <Text key={`history-${i}`} {...paint('body')} wrap="truncate-end">{line}</Text>
    const before = line.slice(0, at)
    const after = line.slice(at + `tag \`${card.tag}\``.length)

    return (
      <Box key={`history-${i}`} flexDirection="row">
        <Text {...paint('body')}>{before}</Text>
        <Text {...paint('accent')}>{`tag ${card.tag}`}</Text>
        <Text {...paint('body')} wrap="truncate-end">{after}</Text>
      </Box>
    )
  })
  const body: unknown[] = note
    ? [<Text key="note" {...paint('label')}>{note}</Text>]
    : [
        ...(card.updated ? [row('Last updated', card.updated, 'updated')] : []),
        ...lines('Current state', card.current),
        ...(card.milestone ? [row('Milestone', card.milestone, 'milestone')] : []),
        ...(card.board ? [row('Board', card.board, 'board')] : []),
        ...lines('Blocked', card.blocked),
        ...lines('Next action', card.next),
        ...(history.length > 0 ? [<Box key="history-head">{label('History')}</Box>, ...history] : []),
      ]
  const stray = card.strays.map((path, i) => (
    <Text key={`stray-${i}`} {...paint('caution')} wrap="truncate-end">{`${path} is a stray GOALS.md: the convention forbids one on a forge tracker; nothing reads it`}</Text>
  ))
  const rows = body.length + stray.length + (stray.length > 0 ? 1 : 0)

  return panel(
    {
      title: 'Plan',
      code: card.error ? undefined : `${card.tracker.toUpperCase()} ${card.path}`,
      width: cols,
      bracketed: true,
      resize: { key: PLAN_HANDLE, rows: Math.max(PLAN_FLOOR, rows), held, min: PLAN_FLOOR },
    },
    <Box flexDirection="column" flexGrow={1}>
      {body as never}
      {stray.length > 0 && <Box key="stray-gap" marginTop={1} flexDirection="column">{stray}</Box>}
      {!(surface === 'terminal') && (
        <Box marginTop={1} flexDirection="row" justifyContent="flex-end">
          <Text key="compass-version" {...paint('label')} size="caption">{`COMPASS ${VERSION}`}</Text>
        </Box>
      )}
    </Box>,
  )
}

/** The Compass pane: the sprint carousel and its legend, then what another mod contributes (ADR-0048). */
export const registerPane = (on: On) => {
  on('ui.render', { component: 'CommandOutput', props: { command: 'compass' } }, async ($, e, next) => renderOutput($, e) ?? next(e))
  on('ui.render', { component: 'CommandOutput', props: { command: 'goals' } }, async ($, e, next) => renderOutput($, e) ?? next(e))
  // A drag on a handle in the pane: the rows it asks for are held for this surface, or let go back to automatic (ADR-0053).
  on('ui.message', { requestId: PANE }, async ($, e, next) => (await resizeAnswer(e, MINS, fn => update($, panelRows, fn))) ?? next(e))
  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e, next) => {
    // What another mod contributes to this pane (agent-watch's meter and Sessions panel, ADR-0048): drawn after the board, whichever mod loaded first.
    // A rejected next(e) is no contribution, and neither is core's own drawing (isEngineElement): a throw here, or an element the engine refuses, would make it draw its own pane in place of the board.
    let isRejected = false
    const resolved = await next(e).catch((error: unknown) => {
      isRejected = true
      noteBelow($, `rejected: ${error instanceof Error ? error.message : String(error)}`)
      return undefined
    })
    if (!isRejected) noteBelow($, resolved === undefined ? 'resolved nothing' : `resolved ${typeof resolved}${typeof resolved === 'object' && resolved !== null ? ` (type ${String((resolved as { type?: unknown }).type)})` : ''}`)
    const contributed = isEngineElement(resolved) ? undefined : resolved
    const ui = $.ui.resolve(e)
    const { Box, Text } = ui
    const { outline, panel, pressable } = kit(ui, e.surface)
    const [sprintList, declared, taskList, at, where, opened, scrolled, from, foldChoices, heldRowsMap, card] = await Promise.all([
      read($, sprints),
      read($, focus),
      read($, tasks),
      read($, now),
      read($, goalsPath),
      read($, openCard),
      read($, railStart),
      read($, source),
      read($, sprintFolds),
      read($, panelRows),
      read($, forge),
    ])
    // A `.ai/` board's where is its folder, then after a newline what its roadmap's unreadable rows say.
    const [place = '', note = ''] = where.split('\n')
    const isTerminal = e.surface === 'terminal'
    const cols = Math.max(COLUMN_MIN, e.props.bodyColumns)
    if (from === 'forge' && card !== null) {
      return (
        <Box flexDirection="column" flexGrow={1}>
          {planPanel(ui, e.surface, card, cols, heldOf(heldRowsMap, e, PLAN_HANDLE))}
          {contributed as never}
        </Box>
      )
    }
    // The pane's own room: the columns take what the board's chrome leaves, and
    // fold their done stories past it. A pane shorter than that scrolls.
    const rows = Math.max(16, e.props.scroll.bodyRows)
    // A drag on the handle on the board's edge holds its body at a height (ADR-0053): the columns take what the header and legend leave.
    // The legend wraps to the frame's inner width: its rows count in the body, the held floor and the room. A desktop's
    // content box can measure a cell short of the count (as the columns' `inner` below), so the legend is laid out a cell narrower there.
    const legendCols = Math.max(1, cols - FRAME_COLS - (isTerminal ? 0 : 1))
    const legend = legendRows(legendCols, !isTerminal)
    const sprintsMin = MINS[SPRINTS_HANDLE] - 1 + legend
    const heldRaw = heldOf(heldRowsMap, e, SPRINTS_HANDLE)
    const held = heldRaw === undefined ? undefined : Math.max(sprintsMin, heldRaw)
    const room = held !== undefined ? Math.max(BOARD_FLOOR, held - BODY_EXTRA_ROWS - legend) : Math.max(BOARD_FLOOR, rows - BOARD_CHROME_ROWS - legend)

    const { cur, focusId, isGuess } = focusOf(sprintList, declared, taskList)
    // The Sprints panel is a bracketed frame: what it holds is four cells narrower than the pane.
    const body = Math.max(1, cols - FRAME_COLS)
    const view = carousel(body, sprintList.length, cur, scrolled)
    const { first, centred, later, columnWidth, cardWidth, inner } = view
    const shown = sprintList.slice(first, first + view.count)
        // A fold toggle (`▾ HIDE` open, `▸ SHOW …` folded) in the control role, with its hotkey on the terminal only.
    // Every press here is a `pressable`: a desktop draws a Button's words in its own colour, so there they are a Text beside it (TASK-0241).
    const foldButton = (key: string, hotkey: string | undefined, text: string, flip: () => void) =>
      pressable({ key, label: text, role: CONTROL, hotkey: isTerminal ? hotkey : undefined, onPress: flip }, <Text {...paint(CONTROL)}>{text}</Text>)
    // A press sets the choice to the opposite of what is drawn now.
    const flipSprint = (n: number, isFolded: boolean) => () => void update($, sprintFolds, now => ({ ...now, [n]: !isFolded }))
    // `k` folds the current sprint's rows, the one the carousel centres.
    const currentN = sprintList[cur]?.n
    const scrollTo = (start: number | null) => () => void update($, railStart, () => start)

    // A run of the rail, `height` rows tall. The terminal joins `│` cells into
    // one line; a desktop draws each row as a line of text with spacing
    // between, which breaks them into dashes. There the rail is the left edge
    // of a bordered Box, the rest of it clipped away: one unbroken line.
    // The desktop's rail sits in a two-cell slot, on the boundary of its cells (`left` 1), where a glyph drawn centred in two cells has its centre.
    const railRun = (height: number) =>
      isTerminal ? (
        <Box flexDirection="column" width={1}>
          {Array.from({ length: height }, () => (
            <Text {...paint('line')}>│</Text>
          ))}
        </Box>
      ) : (
        <Box key="rail" width={RAIL_GUTTER} height={height} overflow="hidden">
          <Box
            position="absolute"
            top={-1}
            left={1}
            width={3}
            height={height + 2}
            borderStyle="single"
            borderColor={keyOf('line')}
          />
        </Box>
      )

    const drawRow = (row: Row) => {
      if (isRailRow(row)) return railRun(1)
      const prefix = row.prefix ? (
        <Box flexDirection="row" width={RAIL_GUTTER}>
          {railRun(1)}
        </Box>
      ) : null
      // `fit` cuts a name by characters; a desktop's proportional font can
      // still run it long, so it is cut at the edge rather than wrapped onto
      // a second row, and the dot never gives up its cell.
      // On a desktop the glyph is centred in two cells, so its centre is the rail's line; the name loses the space that gave it room.
      const glyph = row.glyph ? (
        <Box key="glyph" flexShrink={0} {...(isTerminal ? {} : { width: 2, justifyContent: 'center' as const })}>
          <Text {...paint(row.role)}>{row.glyph}</Text>
        </Box>
      ) : null
      // The hierarchy is the role: the focus and the current sprint primary
      // with weight, a finished or parked one the label role, the rest body.
      // The words as drawn, cut by `fit`: a pressable's blank is sized to these, never to the uncut name (TASK-0252).
      const nameText = row.text ? `${row.glyph && isTerminal ? ' ' : ''}${fit(row.text, Math.max(4, columnWidth - row.prefix.length - 3))}` : ''
      const name = row.text ? (
        <Text {...paint(nameRole(row))} {...(row.bold ? PEAK : {})} wrap="truncate-end">
          {nameText}
        </Text>
      ) : null
      if (row.fold) {
        const { n, isFolded } = row.fold
        return (
          <Box flexDirection="row">
            {prefix}
            {foldButton(`fold-s${n}`, n === currentN ? 'k' : undefined, row.text, flipSprint(n, isFolded))}
          </Box>
        )
      }
      if (!row.card || !row.key) {
        return (
          <Box flexDirection="row">
            {prefix}
            {glyph}
            {name}
          </Box>
        )
      }

      // The name is the press that opens the card, or closes it. The dot
      // stays a Text beside it: a desktop draws a Button as a native one,
      // whose label loses the colors of the Texts in it; there the name is
      // a Text too, the press laid over it (`pressable`, TASK-0241).
      const key = row.key
      const toggle = () => void update($, openCard, open => (open === key ? null : key))
      const dot = (
        <Box flexDirection="row">
          {prefix}
          {glyph}
          {pressable({ key, label: nameText || ' ', role: nameRole(row), onPress: toggle }, name ?? ' ')}
        </Box>
      )
      return dot
    }

    // The open card, under the columns and as wide as the board (S019.T022):
    // in a sprint's column it had a quarter of the pane, every line cut. A
    // panel in a square `line` frame, no fill: the title uppercase in the
    // primary role, the status in its role with its glyph, the rest body and
    // label. No line is padded, and each wraps rather than being cut where a
    // surface measures it wider than its cells.
    const drawCard = (open: Card) => {
      return (
        /* The terminal draws `single` with square corners, ┌┐. A desktop
           rounds every border whatever its style, so there the panel is
           padded and framed by four straight edges laid over it. */
        <Box
          key="open-card"
          marginTop={1}
          width={isTerminal ? cardWidth : cardWidth - 1}
          flexDirection="column"
          {...(isTerminal ? { borderStyle: 'single', borderColor: keyOf('line'), paddingX: 1 } : { paddingX: 2, paddingY: 1 })}
        >
          {!isTerminal && outline()}
          {open.lines.map(line => (
            <Text
              {...paint(line.role ?? (line.bold ? 'primary' : line.dim ? 'label' : 'body'))}
              {...(line.bold ? PEAK : {})}
              mono
              wrap="wrap"
            >
              {line.bold || line.role ? line.text.toUpperCase() : line.text}
            </Text>
          ))}
        </Box>
      )
    }

    // A `.ai/` board marks every open sprint current; GOALS.md has one.
    const hasOpen = sprintList.some(one => one.isOpen)
    const title = boardTitle(sprintList, cur)
    const layOut = (room: number) => shown.map(one =>
      columnRows(one, {
        isCurrent: hasOpen ? one.isOpen === true : one.n === sprintList[cur]?.n,
        focusId,
        isGuess,
        declared,
        tasks: taskList,
        room,
        // A desktop's content box can measure a cell short of the count; a cell to spare keeps a line from wrapping again.
        // The desktop card is itself a cell narrower than `cardWidth` (its right edge stays inside the frame), so two.
        inner: isTerminal ? inner : Math.max(4, inner - 2),
        nowMs: at,
        isFolded: foldChoices[one.n] ?? one.status === 'done',
      }),
    )
    // A held board makes room for the open card under its columns: the card's rows come off theirs, so they fold their
    // leading done stories rather than being cut at the bottom (S019.T022). A board that sizes itself grows instead.
    const isOpenRow = (row: Row) => row.card !== undefined && row.key !== undefined && row.key === opened
    const unheld = layOut(room)
    const shownCard = unheld.flat().find(isOpenRow)?.card
    const laid = held !== undefined && shownCard ? layOut(Math.max(BOARD_FLOOR, room - 1 - cardHeight(shownCard))) : unheld
    const columns = laid.map(list => (
      <Box flexDirection="column" width={columnWidth}>
        {list.map(drawRow)}
      </Box>
    ))
    // What the body takes as drawn when it sizes itself: the longest column, the header and the legend.
    const openedCard = laid.flat().find(isOpenRow)?.card
    const bodyRows = Math.max(1, ...laid.map(list => drawnRows(list))) + (openedCard ? 1 + cardHeight(openedCard) : 0) + BODY_EXTRA_ROWS + legend

    // The carousel's controls; on the terminal, with the pane focused, h and
    // l scroll it and c goes back to the current sprint.
    const header = (
      <Box flexDirection="row" justifyContent="space-between">
        {first > 0 ? (
          pressable({ key: 'earlier', label: `‹ ${first} PREV`, role: 'body', hotkey: isTerminal ? 'h' : undefined, onPress: scrollTo(first - 1) }, <Text {...paint('body')}>{`‹ ${first} PREV`}</Text>)
        ) : (
          <Text> </Text>
        )}
        {first === centred ? (
          <Text {...paint('label')} tabular>{title.toUpperCase()}</Text>
        ) : (
          pressable({ key: 'current', label: `↺ ${title.toUpperCase()}`, role: 'body', hotkey: isTerminal ? 'c' : undefined, onPress: scrollTo(null) }, <Text {...paint('body')}>{`↺ ${title.toUpperCase()}`}</Text>)
        )}
        {later > 0 ? (
          pressable({ key: 'later', label: `${later} NEXT ›`, role: 'body', hotkey: isTerminal ? 'l' : undefined, onPress: scrollTo(first + 1) }, <Text {...paint('body')}>{`${later} NEXT ›`}</Text>)
        ) : (
          <Text> </Text>
        )}
      </Box>
    )

    return (
      <Box flexDirection="column" flexGrow={1}>
        {panel(
          {
            title: 'Sprints',
            code: sprintList.length === 0 ? undefined : `${sprintList.length} sprint${sprintList.length === 1 ? '' : 's'}${from === 'ai' && note ? ` · ${skippedOf(note)}` : ''}`,
            width: cols,
            bracketed: true,
            resize: { key: SPRINTS_HANDLE, rows: bodyRows, held, min: sprintsMin },
          },
          <Box flexDirection="column" flexGrow={1}>
            {sprintList.length === 0 ? (
              <Text {...paint('label')}>
                {from === 'ai'
                  ? /\.ai-layout\.json: | is not read as a plan layer /.test(where)
                    ? where
                    : `No sprints in ${place || '.ai/'}: ${note || "its roadmap's Sprint history has no rows"}`
                  : `No sprints in ${where || GOALS_FILE} — run /goals init`}
              </Text>
            ) : (
              header
            )}

            <Box key="sprint-columns" flexDirection="row" flexGrow={1} {...(held !== undefined ? { flexShrink: 1, overflow: 'hidden' as const } : {})}>
              {columns}
            </Box>
            {openedCard && drawCard(openedCard)}
            {/* The status legend belongs to the board: inside its frame, laid out in the rows `legendLayout` counts; no item shrinks or wraps inside its row. */}
            <Box key="status-legend" marginTop={1} flexDirection="column">
              {legendLayout(legendCols, !isTerminal).map((row, at) => (
                <Box key={`legend-row-${at}`} flexDirection="row" columnGap={LEGEND_GAP}>
                  {row.map(item =>
                    item.status === undefined ? (
                      <Box key="compass-version" flexGrow={1} flexShrink={0} justifyContent="flex-end">
                        <Text {...paint('label')} size="caption" wrap="truncate-end">{`COMPASS ${VERSION}`}</Text>
                      </Box>
                    ) : (
                      <Box key={item.status} flexDirection="row" flexShrink={0}>
                        <Text {...paint(STATUS[item.status].role)} size="caption">{STATUS[item.status].glyph}</Text>
                        <Text {...paint('label')} size="caption" wrap="truncate-end">{` ${STATUS[item.status].label.toUpperCase()}`}</Text>
                      </Box>
                    ),
                  )}
                </Box>
              ))}
            </Box>
          </Box>,
        )}

        {contributed as never}
      </Box>
    )
  })
}

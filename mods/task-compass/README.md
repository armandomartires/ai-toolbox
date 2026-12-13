# task-compass

> **Status: experimental.** Every feature of this mod is experimental while ai-toolbox is in its development stage (decided 2026-11-04, issue #5). A feature leaves experimental only through the live-verification gate (#9). Status is recorded in `claude/status.json`.

A Claude Code mod that keeps a **Compass** pane beside the chat: your project's sprints as a timeline, the story being worked on, and Claude's live tasks under it. The sprints come from a `GOALS.md` kept in the project's `.ai/` folder, or from a project-workflow `.ai/` plan (below); a project that tracks its work on a forge gets a read-only state card instead (below). It follows your Claude Code theme (`ADR-0071`): it paints only with the theme's own keys, so light, dark, the desktop's light/dark switch and a custom theme all carry over, and nothing is set by hand. Monochrome, colour for state only, uppercase labels.

| Desktop app | Terminal |
|---|---|
| ![The Compass pane in the desktop app: two sprints side by side, the current one in the middle with an in-progress story, Claude's live tasks under it, and stories in review, blocked, to do and backlog](docs/compass-desktop.png) | ![The same board in a terminal, drawn in cells](docs/compass-terminal.png) |

*Drawn by the mod preview (`scripts/preview-mods.py`) from the test kit's own render of the `Compass pane` scene at 76×40 cells, in the dark theme, before 0.15.0: the colours shown are the old fixed palette; the pane now takes your theme's.*

- **Sprints side by side** (up to three columns, as many as the width gives 22 cells each): each sprint is a vertical rail, its stories dots down the rail in file order, the current sprint marked `◉` in bold and placed in the middle. `‹ n PREV` and `n NEXT ›` say what doesn't fit; click them to scroll the sprints one at a time, and `↺ Sn/m` to go back to the current one. In the terminal, with the pane focused, `h`, `l` and `c` do the same.
- **Progress** under each sprint's dot: `▰▰▰▱▱ 3/5` stories done, in the theme's error colour and marked `LATE` once a sprint that is not done has run past the last date on its `Dates:` line. Under it, dim, are the sprint's dates: `11-02 → 11-13` in one year, `26-12-28→27-01-08` across two years (no spaces, to fit a narrow column), a lone date as a one-day sprint (`10-18 → 10-18`), `11-02 →` while it has a start and no completion date, and no row for a sprint with no start date. A folded sprint still shows it; the sprint's card keeps the full `Dates:` text.
- **The story being worked on** is `text` with `▸` (or `~` when the mod matched it from the wording of Claude's live task). Claude's live task list (`TodoWrite`, `TaskCreate`/`TaskUpdate`, or the desktop app's plan list) hangs under it as small dots. The app's end-of-turn wrap-up ticks the list off only when no step is still pending; mid-plan it leaves it as it is.
- **Click a name** beside a dot for a card, a square panel framed by a line, with no fill, its title uppercase and its status as glyph and word in the status's colour, that opens under the sprint columns, as wide as the board: a story's full title, status, sprint and details; a sprint's goal, dates, days left and progress; a task's text and status. Every field is wrapped in full, never cut, and a word longer than a line (a brief's path) is broken across lines. Click the name again to close it. The columns do not move when a card opens. A long column folds its leading done stories into one dot.
- **Fold a sprint**: under each sprint's progress bar `▾ HIDE` folds its stories and tasks to `▸ SHOW N`; in the terminal `k` presses the current sprint's toggle: it folds an open sprint, and opens a done one, which starts folded. A sprint that is done is folded by default (0.14.0), and a sprint that turns done during the session folds by itself; the toggle sets your choice for that sprint, which then stays whatever happens to its stories, until you press it again. On the desktop the rail runs through the centre of each sprint's circle.
- **Resize the board** (0.10.0, `ADR-0052`; the shared panel's handle since 0.11.0, `ADR-0053`): drag the grip on the Sprints panel's bottom edge (`━━━━━━━━` in a terminal, a thick bar on the desktop) up or down and the board's columns follow, never under 9 rows, 6 of them columns; they fold their done stories into one dot past what you gave them, as on a short pane. Double-click the grip to go back to automatic, the height the pane gives it. Once a click has given the grip the focus, `↑` and `↓` move it a row and `r` resets it. The height holds for this session, on the terminal and the desktop separately. On mobile and in VS Code there is no handle and the board sizes itself.
- **Contributions**: below the Sprints board the pane draws whatever another plugin adds to it (`ADR-0048`), whichever of the two loaded first (seen live with agent-watch innermost; the engine's own drawing beneath the pane is left out). [agent-watch](../agent-watch/README.md) adds its progress meter and its Sessions panel there (the status sunburst, KPI row and hierarchy table), and owns it: Compass has no Sessions panel, no Subagents list and no `s` hotkey of its own. Without agent-watch the pane is the board alone.

## Portability

The mod's Claude Code plugin is `claude/` (`ADR-0054`). The board logic every harness shares, parsing `GOALS.md`, setting a story's status, reading a project-workflow plan, is `core/`; each harness folder carries byte-identical copies of the core modules it uses (`check-mods.py` rule 10), because a harness loads its own folder alone.

| Harness | Status | Install |
|---|---|---|
| Claude Code | Supported: `claude/`, the full Compass pane, the `story` tool, `/compass` and `/goals`. | Loads from the organization library (`ADR-0072`); `python3 scripts/dev-mods.py task-compass` loads the checkout copy for development. |
| OpenCode | A port, `opencode/` (`TASK-0254`): the `story` tool on `.ai/GOALS.md` (`index.ts`) and a sidebar slot listing the current sprint's stories (`tui.tsx`). No pane, carousel or cards, no `.ai/` plan, no `/compass`; on a forge project (`tracker.conf`) the tool and the sidebar decline and write no `GOALS.md`. Written against `@opencode-ai/plugin` 1.18.30, the plugin package on the host; not yet seen in a live TUI. | `scripts/install.sh --client opencode` copies it to `~/.config/opencode/mods/task-compass/` with an entry `~/.config/opencode/plugins/task-compass.ts`; list `mods/task-compass/tui.tsx` under `"plugin"` in `~/.config/opencode/tui.json` for the sidebar. |
| Codex | A plugin bundle, `codex/` (`TASK-0255`): Codex draws no UI, so a `SessionStart` command hook gives the session the current sprint's open stories, an MCP stdio server (`scripts/mcp-server.ts`, plain node 22.18 or later) exposes the `story` tool, and the `board` skill shows and edits the board; on a forge project (`tracker.conf`) the hook and the tool decline and write no `GOALS.md`. Bundle 0.2.0 (`S019.T027`) is laid out as Codex 0.154 loads it, and its `story` tool takes `cwd`, the session's folder; not yet imported from a workspace marketplace. | `scripts/install.sh --client codex` copies it to `~/.codex/plugins/task-compass/` when `~/.codex` exists; then a marketplace entry names it (a workspace admin imports the marketplace), and Codex restarts. |

## Install

It is in the organization's plugin library: open https://claude.ai/customize/plugins/plugin_01H5UJKC94BT6JqoyJoq4KNu, or in Claude Code add the organization library under `/plugin` → Marketplaces and run:

```
/plugin install task-compass@claudeai-organization-library
```

Mods need Claude Code 2.1.308 or later. The pane reads `.ai/GOALS.md`; `/goals init` writes a starter one where the project tracks its work in files and has none. A project whose `tracker.conf` names a forge gets a Plan card instead (below).

## Statuses

| Status | In GOALS.md | Dot | Colour (theme key) |
| --- | --- | --- | --- |
| Backlog | plain item, `- Idea` | ◌ | dimmed `subtle` |
| To do | `- [ ] Story` | ○ | `inactive` |
| In progress | `- [>] Story` | ◐ | `suggestion` |
| In review | `- [?] Story` | ▲ | `warning`: it waits on a person |
| Blocked | `- [!] Story` | ◆ | `error` |
| Done | `- [x] Story` | ● | `text` |

The colours are those theme keys, resolved by Claude Code in your theme. `/compass` takes no theme argument any more (0.15.0): an argument it does not know changes nothing about the colours.

## GOALS.md

The file lives at `GOALS.md` in the project's planning folder: `.ai/`, or the `root` a `.ai-layout.json` declares. Only `AGENTS.md` and `CLAUDE.md` belong at the project's root. A project that still has a `GOALS.md` at its root is moved over for you:

- Only a root `GOALS.md`: the mod copies it, unchanged, to `.ai/GOALS.md` and reads that from then on. A mod cannot delete files, so the root one stays; `/goals` and Claude tell you it is a leftover and how to delete it. If the copy cannot be written, the root file is read and written in place.
- Both exist: the one in `.ai/` is the board; the root one is never read or overwritten, and is reported as a leftover.
- Neither exists: nothing is written when the project opens. `/goals init` creates `.ai/GOALS.md`, unless `tracker.conf` names a forge (below).

The project is the session's root folder, which a shell `cd` does not move. When that folder has no board, the mod uses the nearest folder above it that has one, up to the repository's top. It never looks inside a `.ai/` folder and never starts a board there: a session started in `<project>/.ai` uses `<project>/.ai/GOALS.md`. The OpenCode and Codex ports find their folder the same way.

Older versions of the mod (0.1.x, 0.2.0) read only the root file, so a project that moved to `.ai/GOALS.md` looks empty to them until they update.

```markdown
# Project

## Sprint 1 — Foundations
Goal: The first outcome this project must deliver
Dates: 2026-11-02 → 2026-11-13
- [>] First story
  Indented lines are the story's details, shown in its card
- [ ] Second story
- Idea for later

## Sprint 2 — Next
Goal: The outcome after that
- [ ] A story for sprint 2
```

Each `## ` heading is a sprint; `Goal:`, `Dates:` and `Status:` lines under it are optional. A sprint without `Status:` takes its status from its stories. Stories are numbered `<sprint>.<story>` in file order (`2.3`). A file with no `## ` heading is read as one sprint.

**Dates are kept for you** (0.14.0) when the `story` tool changes a status of a `GOALS.md` board (the same on Claude Code, OpenCode and Codex; the `.ai/` plan layer is read-only and never stamped). The day is today's UTC date. The first story moved to in progress, review, blocked or done sets the sprint's start when it has none; the last story done sets its completion date (the start too if it had none); reopening a story of a sprint that was complete clears the completion date and keeps the start. They are written `Dates: 2026-12-12 →` while open and `Dates: 2026-12-12 → 2026-12-13` when complete; a sprint with no `Dates:` line gets one under its heading (after a `Goal:` line that follows it). A `Dates:` line that is free text, not a start, an arrow and an optional end (`->` or a dash also read, and `(open)` means not completed), is left as written. A planned end date on a sprint that is still under way is not touched until the sprint is done. A file with no `## ` heading is never stamped.

## Claude keeps the board up to date

You do no upkeep. The mod gives Claude a `story` tool whose description carries the board and asks Claude to keep it current unprompted: it calls the tool with a story id and a status when it starts a story, sends it for review, finishes it or gets stuck, and the tool rewrites that story's checkbox in `.ai/GOALS.md`. When Claude takes on work the board has no story for, it adds one under the sprint it belongs to. A story Claude sent for review becomes done once you have seen it and moved on without asking for changes. Claude's live task list counts as finished when Claude wraps up its turn. You can still edit the file by hand; the pane re-reads it within a few seconds.

## Projects that plan in `.ai/`

A project with no `GOALS.md` (under `.ai/`, or a root one the mod has yet to copy there) whose `.ai/` layer follows the project-workflow convention gets its board from that plan, read-only. The layer is found through `.ai-layout.json`, or `.ai/` with `00.CONVENTIONS.md` by default, and must have a `30.ROADMAP.md`.

- **Sprints** are the rows of the roadmap's *Sprint history* table, named `S087`. A row starts with `S087_Name` (the documented form, backticks optional) or, tolerated, `S087` followed by a name in free text (`` `S087` Net box model ``, kept as written; only the `S087_NetBoxModel` form is read as words). A table with rows but none readable, or with some skipped, is said so by the pane and the story tool, with the count. A brief whose sprint has no row still shows, as a sprint labelled `S###` with no title or dates, its goal saying it is missing from the roadmap. A sprint is **open** when at least one of its tasks is not done and its Dates cell says `(open)`; when no row of the roadmap says `(open)`, a Dates cell with no end date (empty, or `2026-10-19 –`) is enough. A sprint derived from briefs alone has no Dates cell, so with no `(open)` row and an unfinished brief it counts as open. Every open sprint is current: they sit together in the middle, as many as the pane's width allows, and the caption reads `S087–S089 open · 88 sprints`.
- **Stories** are the task briefs in `tasks/` (`S087_Name.T004_Name.md`, or `S087.T004_Name.md`), named `S087.T004`. A task's status is the first words of its brief's `**Status**:` line: `completed`, `complete`, `done`, `closed`, `resolved` and `cancelled` are done; `not started` is to do; `in progress`, `blocked` and `in review` are what they say. Any other status shows as to do, its own words on the card, and the sprint's card counts them. Change records and the template are not tasks.
- **The pane never writes `.ai/`.** The `story` tool there only records which task Claude is on; a status changes in the brief, under the project's own rules, and the pane picks it up within a few seconds. `/goals init` declines in such a project.
- On a project that tracks its work in files, a `GOALS.md`, if there is one, wins over `.ai/`: the mod never creates one on its own in such a project, only `/goals init` does. A malformed `.ai-layout.json` is reported in the pane and by `/goals`, not guessed past.

## Projects that track work on a forge

`tracker.conf` in the project folder (the one the board is found in; a folder with a `tracker.conf` counts) decides (`ADR-0037`, `ADR-0068`): `tracker = files | gitlab | github`, with `gitlab_project = group/name` or `github_repo = owner/name`, names only, never a host or URL. No `tracker.conf` means `files`, and nothing in this README changes for such a project. When it names a forge the tasks are issues there, so there is no sprint board:

- **The Plan card** replaces the Sprints board. It is a read-only `Plan` panel, headed by its code, drawn uppercase as `GITLAB GROUP/NAME` or `GITHUB OWNER/NAME`, and resizable like the others, read from the forge variant of `20.PLAN.md` in the planning folder (`.ai/`, or the `root` a `.ai-layout.json` declares). It shows the *Last updated* line, *Current state*, the *Milestone* and *Board* of *Open milestone and board*, *Blocked*, *Next action* and *History*, at most six lines of each, with the `pre-forge-migration` tag named in the theme's accent colour.
- **Nothing is written or fetched.** The mod calls no forge and no network; the project's own rules keep `20.PLAN.md` current, and the pane re-reads it, and `tracker.conf`, within a few seconds. The `story` tool and `/goals` write nothing and say so, and `/goals init` declines: `This project tracks its work on gitlab group/name per tracker.conf; its tasks are issues there, and no GOALS.md is written.`
- **A stray `GOALS.md` is reported, not read.** The forge wins over it: it is neither copied, drawn nor overwritten, and the panel adds a line in the theme's warning colour, `<path> is a stray GOALS.md: the convention forbids one on a forge tracker; nothing reads it`. Claude is told to mention it once and offer to delete it.
- **A missing `20.PLAN.md` is reported**: `No 20.PLAN.md in <folder>: on a forge tracker this file holds the project's state (project-workflow templates/forge/20.PLAN.md); the board is on gitlab group/name.` A plan that lacks the forge variant's sections is reported the same way (`<path> is not the forge variant of 20.PLAN.md ...`).
- **An invalid `tracker.conf` is reported, not guessed past** (an unknown key, a key set twice, a missing `tracker` or path, a host or URL where a project path belongs, a leading byte-order mark). The panel shows the file's full path and the fault, `<folder>/tracker.conf:<line>: ...`, with no code in its header. `/goals`, the `story` tool and `/goals init` show one sentence with the file's name only: `Compass cannot read this project's tracker.conf:<line>: <fault>. Fix the declaration; no GOALS.md is written.` The mod does not fall back to files and no `GOALS.md` is written.
- **An unreadable `tracker.conf`** (it exists as a file but cannot be read) is reported the same way and read again on the next tick: the panel shows `<folder>/tracker.conf: the file is not readable`, and `/goals` and the `story` tool say `Compass cannot read this project's tracker.conf: the file is not readable. No GOALS.md is written.` A `tracker.conf` that is a folder counts as absent, so the project is a files project.
- **An unreadable `20.PLAN.md`** (present but not a readable file) is not called the wrong variant: the panel, `/goals` and the `story` tool say `Compass cannot read <path>/20.PLAN.md: it is not a readable file. Nothing is written.` and the plan is read again on the next tick.

The OpenCode and Codex ports read `tracker.conf` too, and on a forge they decline only; they draw no card. They do not all say the same: the OpenCode sidebar titles the forge (`Forge: gitlab group/name`) and, for an invalid or unreadable conf, shows the fault as its title (`tracker.conf:<line>: ...`, or `tracker.conf: the file is not readable`). The OpenCode and Codex `story` tools and the Codex SessionStart hook print the decline sentence for a forge, `This project tracks its work on gitlab group/name per tracker.conf; its tasks are issues there, and no GOALS.md is written.`, and the `Compass cannot read this project's ...` sentence for a bad conf.

## Commands

- `/compass` opens the pane again if you closed it, and answers with a panel of the board's counts.
- `/goals init` writes a starter `.ai/GOALS.md` where the project tracks its work in files and has none, or, where the folder cannot be written (a session in `/`), says so in one sentence, `Compass cannot write <path>: <cause>. Nothing was written.`; `/goals` reloads the board and says where it read it from, drawn as a GOALS panel of the last eight sprints with their progress. In a `.ai/` project, `/goals` lists the open sprints and `init` writes nothing. On a forge project both decline: `/goals` names the tracker and says where the state is, and `init` writes nothing. If the project's `.ai-layout.json` is invalid, `/goals` reports the layout error instead: `Compass cannot read this project's plan: <path>/.ai-layout.json: <fault>. Fix the declaration; no GOALS.md is written.`

## Not yet verified

Version 0.15.3 (`S019.T034`): the `story` tool's description fits the 4096 characters the model reads. Done sprints in a row fold into one line and an open sprint's done stories into a count, only as far as the board needs, so the backlog at the end is no longer cut.

Version 0.15.2 (`S019.T032`): the 0.15.1 live check failed on a desktop pane, where the Sprints frame closed after the legend's first row and the open story card's bottom edge ran through the legend. The board now lays the legend's rows out itself, one Box per row, and outlines the open card with the shared kit's `outline()`, anchored to the card's own box, a cell narrower so its right edge stays inside the frame; no legend item shrinks or wraps, and the card's text keeps a cell to spare. Tested in the mod test kit (props, not layout), not yet seen live.

Version 0.15.1 (`S019.T032`): the Sprints frame counts every row the status legend wraps to (`legendRows`: the six statuses, and on the desktop `COMPASS <version>`, about 65 and 81 cells), so on a narrow pane the frame's bottom border no longer cuts through the legend; a held board gives its columns the room under the whole legend and a drag cannot hold it shorter. Tested in the mod test kit (props, not layout), not yet seen live on a narrow desktop pane.

Version 0.15.0 (`S019.T031`): the pane, its cards, the `/compass` and `/goals` panels and the resize handle paint with theme keys and no hex, and follow the light/dark theme, the desktop's switch and a custom theme; `/compass theme dark|light|auto` is gone. Tested in the mod test kit (a walk of every drawn tree for a hex colour), not yet seen live in a light or custom theme, on the desktop or in a terminal.

Version 0.14.0 (`S019.T028`): at most three columns, the dim dates row under each sprint's progress line, the dates the `story` tool stamps on every harness, and a done sprint folded by default (with its toggle) are tested in the mod test kit and on node, and have not been seen in a live session, on the desktop or in a terminal. A pane that had folded sprints under 0.13.x starts with no choices: they were kept under another key.

Version 0.13.6 (`S019.T026`): a `.ai/` whose roadmap has no entry point beside it (`00.CONVENTIONS.md`, or what `.ai-layout.json` names) no longer opens an empty board in silence. The pane, the story tool and `/goals` say `<root>/<entry point> is missing, so <root> is not read as a plan layer`; the entry point stays required. Tested in the mod test kit; not yet seen in a live session.

Version 0.13.5 (`S019.T025`, verified, kept here for 0.13.3 and 0.13.2 below): a story in its own sprint's column drops that sprint's `S###.` prefix and the dash after the task id (`T023 agent-watch …`); the open card under the columns keeps the full title. Seen live on 2026-12-12.

Version 0.13.3 (`S019.T021`): a view-mode roadmap, one with no sprint row, naming its sprints from the briefs is tested in the core tests and has not been seen in a live session.

Version 0.13.2 (`S019.T022`): the open card under the columns, as wide as the board, is tested in the mod test kit and drawn by the preview on both surfaces, and has not been seen in a live session, nor have `/goals init`'s answer to a refused write, the held board making room for the card, and the wrap-up that leaves a pending plan unticked. In a desktop app the card's lines are wrapped a cell short of its width, as the 0.13.1 card was cut by about that much; that margin is a reading of the reported screen, not a measurement.

Version 0.13.1: the tolerated roadmap spelling, the counted unreadable-row messages, the sprints derived from briefs and the relaxed open rule are tested in the mod test kit with in-memory projects, and were seen live on 2026-12-12 (0.13.5, Claude desktop) on a fixture with the same spellings, a row with no id and a brief with no row: the titles, `1 ROW SKIPPED`, the derived S004 and the open rule as tested. Not seen on the project that showed the fault.

Version 0.13.0 (`S011.T035`, `ADR-0068`): the Plan panel for a project whose `tracker.conf` names a forge has not been seen in a live session, on the desktop or in a terminal, and no real forge-tracked project was used; it is tested in the mod test kit and the three node suites, with scratch folders. The OpenCode and Codex declines are tested the same way and have not loaded in their clients. `tracker.conf` is read from the project folder the board is found in.

Version 0.12.6 (`S019.T002`): the board is found from the session's root (`$.session.root()`), not its working folder. A session whose shell had `cd`'d into `<project>/.ai` used to write `<project>/.ai/.ai/GOALS.md`. Core's `boardFolders` and `projectFolder` walk up to the nearest board, never inside a `.ai/` and not past the repository's top. The OpenCode and Codex ports resolve their folder through them too. Tested in the mod test kit and on node, and seen live on 2026-12-12 (0.13.2, Claude desktop): a `story` call with the shell in `<project>/.ai` updated `<project>/.ai/GOALS.md` and wrote nothing under `.ai/.ai/`. The OpenCode and Codex ports were not run live.

Version 0.12.3 (`TASK-0254`, `TASK-0255`): the board parser, the story tool's logic and the plan reader live in `mods/task-compass/core/`, and the Claude plugin carries byte-identical copies (`check-mods.py` rule 10); behaviour unchanged. The OpenCode port (`opencode/`) and the Codex bundle (`codex/`) have not loaded in their clients yet.

Version 0.12.2 (`TASK-0252`): a Sprints row's press is a blank sized to the name as drawn, cut by `fit`, not to the whole name, and the blank button sits in a box that does not shrink, so the desktop paints no `…` over the name, `‹ PREV`, `NEXT ›` or a fold toggle. Tested in the mod test kit; the kit draws no native button, so only the desktop shows that the mark is gone and a press still lands.

Version 0.11.1 (`TASK-0231`): the board no longer holds a minimum height of the pane's rows, so what another mod contributes to the pane (agent-watch's Sessions panel and meter) sits directly under the board in either load order instead of below the visible pane.

The handle drawn by the shared panel (`TASK-0223`) was seen live in a terminal (2026-11-04); not yet on the desktop, which drew the organization library's 0.9.1 while it was synced.

Version 0.10.0 (`TASK-0221`), the board's resize handle, is tested in the mod test kit and was seen live on the desktop and in a terminal (2026-11-04): the handle on the frame's bottom edge, a drag resizes the panel, a double press goes back to automatic, the framed hint on hover. Not yet seen: the `↑`, `↓` and `r` keys.

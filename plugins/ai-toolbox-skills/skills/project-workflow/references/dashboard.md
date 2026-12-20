# The delivery dashboard

`scripts/build-dashboard.sh` reads a repository's `.ai/` layer and writes one self-contained HTML5 file:
- no CDN and no network call
- hand-rolled SVG charts
- `python3` standard library only

The file opens from `file://`.

```sh
skills/project-workflow/scripts/build-dashboard.sh \
    --root .ai --project my-repo --out docs/dashboard.html
```

| Flag | Meaning |
|---|---|
| `--root` | The governance directory (default `.ai`). The corpus layout is detected. |
| `--repo` | Repository root, for git provenance. Default: `--root`'s parent. |
| `--out` | Output path. Default: `dashboard.html`. |
| `--project` | Accepted for compatibility. The title comes from the directory name, and a mismatch is warned about. |
| `--json PATH` | Also writes the underlying model. |
| `--no-git` | Don't read git; dates fall back to hand-recorded fields. |
| `--theme`, `--css`, `--css-href` | Accepted and ignored, with a warning. Style the page with `dashboard.custom.css` instead (see *Customizing it*). |

**The generator is owned here.** `dashboard/` began as a copy from `sigma-llmwiki`, which is retired; edit it in this repository and extend `scripts/check-dashboard.sh` with the change (`dashboard/OWNERSHIP.md`). It reads decision files named `NNNN-title.md` or `ADR-NNNN-title.md`, and `.ai/id-map.tsv` when present, so a commit whose subject names an old `(TASK-NNNN)` id counts for the renamed brief.

## The tabs

| Tab | Shows |
|---|---|
| Overview | KPI tiles, state distribution, a compact burn-up, throughput, criteria coverage |
| Burn charts | Burn-up, burn-down, scope churn |
| Flow & velocity | Cumulative flow, velocity, throughput, cycle-time control chart, lead time, ageing WIP |
| Forecast | Monte Carlo completion dates: p50, p85, p95 |
| Board | Work in flight and stuck work, owners, criteria counts |
| Roadmap | Sprint timeline, roadmap phases, per-sprint burn charts |
| Backlog | Priority × value, raised vs closed, the full list |
| Dependencies | DAG, critical path, ready frontier, cycles |
| Decisions | ADRs by status and over time, supersession, reviews |
| Activity | Commit heatmap, contributors, commit ↔ task linkage |
| Debt & risk | Corpus defects, risks, open ad-hoc items |
| Data & theme | The source of every number, the token editor, the raw payload |

A tab whose data the corpus does not record says so in a sentence. It never draws an empty chart.

## What the metrics mean

- **Points.** One per task, unless a brief carries `Points:`, `Estimate:`, `Story points:` or `Size:`.
- **Cycle time** runs from Created to closed. **Lead time** runs from the earliest evidence (or Created) to closed. Both are reported at p50 and p85, never as a mean. Quote p85.
- **Throughput** is tasks closed per week. **Velocity** is points per sprint.
- **Cost** is a brief's optional `**Cost**:` line (`- Cost:` in the bullet layout), written at each session's end from agent-watch's `cost` tool by `scripts/brief_cost.py record`, summed over the sessions that worked the task, with one `<!-- cost session … -->` record each under it (ADR-0078), and read only from the brief's header or its `## Status` block (an unindented bullet there), never from indented prose or a code fence; an estimate at list prices, not the bill (ADR-0070). A brief without one is unknown, never $0, and the page counts the closed tasks that lack it; a malformed line is an advisory.
- **Agents** is the optional `**Agents**:` line beside it (`- Agents:` too), one entry per agent type: `reviewer 2 runs · 1 ok 1 partial · 1.23M tok · $2.40 · sonnet-5-5 · 3m46s; …` (a mix `sonnet-5-5 ×2, opus-5-5 ×1`, an optional ` (req <model>)`, `$—` when unpriced, `$1.10+` when partly priced, or `none`). A Cost line's `· 40k tok unpriced` part, or a `+` on a model amount and its total, makes the total a floor, shown with `+`; `$0.00 est. · 0 tok` is a real zero. The Flow tab sums runs, outcomes, tokens, est. cost, model mix and time per type, over every task and per sprint. Outcomes and a mix must count the runs, or the line is an advisory.
- **Burn-up** is the chart to read first, because scope added later shows as a rising top line. Only a sprint gets an ideal burn-down line. The release burn-down uses a three-week trend.
- **Forecast** is a Monte Carlo over the project's own daily throughput, zero days included, with a seed so the same history gives the same forecast.

## Where a date comes from

Closed date, in order of preference:
1. the commit date of a hash recorded in the brief, as an exact 7-character short hash
2. the newest commit whose subject names the task
3. `Updated`
4. a log entry
5. the brief's last git touch

Under "git is the record" (ADR-0033 in ai-toolbox), step 2 is the normal source.

Created date: the `Created` field, then the date git added the brief.

## Fields that must keep their shape

Rename any of these and the dashboard quietly loses data: it degrades to zeros and "unassigned", not to an error.

| Layout | Read from |
|---|---|
| sprint-brief (`project-workflow`) | Filename `S###.T###_Name.md` (the sprint comes only from this). In the first 14–20 lines: `**Status**`, `**Created**`, `**Updated**`, `**Points**`, `**Depends on**`, `**Commits**`. Sections `## Goal`, `## Files touched`. |
| numbered-task (`project-migration`) | Filename `TASK-####-slug.md`. `## Status` with `- Status:`, `- Owner:`, `- Created:`, `- Updated:` (or those lines within the first 40). `## Objective`/`## Goal`. `## Acceptance criteria` and `## Mandatory validations` checkboxes. `## Likely files` bullets. `Commit:` lines anywhere. |
| both | `TASK-####` or `S###.T###` in commit subjects. ADRs: `NNNN-*.md` with `**Status**:` and `**Date**:` in the first 20 lines (a `## Status` section reads as `unknown`). Reviews: `**Date**:`. |
| plans | numbered-task: `tasks/TODO.md` sprint headings (`## … S#`, `Post-S#`) with `- [x] TASK-####` lines; a `planning/sprints/*S#*.md` with "closed/complete" plus a date in its first 40 lines; "No sprint is open" in the first 400 characters of `SPRINT-CURRENT.md`; `## Phase N — Title (complete, date)` in `ROADMAP.md`; `BACKLOG.md` with the backlog as the first table, columns unchanged. sprint-brief: `30.ROADMAP.md` sprint table, `35.AD_HOC_TASKS.md` `### N.` entries under `## Open`/`## Resolved`. |

**A generated roadmap.** Where `30.ROADMAP.md`'s sprint table is generated (`references/generated-sections.md`), its columns are `Sprint | Dates | Tasks | Theme`: the parser reads the sprint label from the first cell, the dates from the second (`start → end`, an open end for an open sprint) and the theme from the fourth. A generated row never carries a commit count, because one would change on every merge. Rows rolled off to `archive/30.ROADMAP.archive.md` leave the table; the dashboard then sees only the sprints still in it, and the briefs still count every task. `scripts/check-index.sh` runs `parse_sprint_table` on a generated table.

## What this does not prove

- **Nothing is audited.** The dashboard renders what the artifacts say (`ADR-0009`).
- **Cumulative flow is reconstructed.** It is built from Created and closed alone, because no schema records status transitions. Band widths are meaningful; the moment a band changed is not.
- **Cycle time includes queue time,** because it starts at Created. No schema has a start field.
- **One point per task measures cadence, not capacity.**
- **Sprint membership comes from the index,** not from the briefs. In the numbered layout that index is `tasks/TODO.md`.
- **Only what parsed is counted.** A brief with no readable status is shown in a warning box and left off the charts.

## Customizing it

Every colour is a CSS custom property, so no chart names a colour directly. There are three ways to customize, from least to most permanent:
1. The theme toggle (`t`).
2. The token editor, on the Data & theme tab. It can export a stylesheet.
3. A `dashboard.custom.css` beside the page. The page links it last.

An inline style from the editor beats the file, so use `!important` in the file if it must win. If you replace the series hues, run `scripts/validate_palette.js` and fix every `FAIL`.

The light and dark themes are each designed separately, not one inverted from the other. The chosen theme is persisted in `localStorage` and in the URL hash, because `file://` pages often cannot use `localStorage`.

## Files tracker only

The dashboard renders the `.ai/` corpus, so it applies only when the project tracks its work in files. When `tracker.conf` names `gitlab` or `github` (`templates/reference/tracker.md`, ai-toolbox `ADR-0037`), the forge's boards and milestones are the view:

- `build-dashboard.sh` exits 2 with `not applicable: tracker = …` and writes nothing.
- `publish-dashboard.sh decision` answers `not applicable` and exits 0: there is nothing to ask. It adds a `STALE` line if `dashboard-publish.conf` still declares targets.
- `render --check` exits 1 while the conf declares targets or a generated pipeline still deploys. `render` refuses to write one.

A missing `tracker.conf` means `files`, so a project that predates it is unaffected. The forge's own charts depend on its tier: GitLab's milestone burndown and burnup are paid, and so are GitHub Projects' historical charts.

## When to rebuild

The local file is rebuilt by the agent as a step, never by a git hook (ai-toolbox `ADR-0029`, `ADR-0035`):

1. **A plan is approved and written.** Once the human approves a plan and every workflow file it touches is written (`20.PLAN.md`, `30.ROADMAP.md`, the briefs, ADRs, `35.AD_HOC_TASKS.md`; in the `project-migration` layout the `PLAN-####`, `TODO.md` and `TASK-####` briefs), rebuild, so the page shows the plan just agreed.
2. **A push is confirmed.** After the push to every remote is confirmed, rebuild. A project that publishes does not need the local file for the page: its pipeline triggers on that push and rebuilds the page from a full clone. Name the pipeline in the task report.

The output is gitignored and never committed: it reads the git log, so a committed copy is stale the moment it lands.

## Publishing it

The local file is the dashboard until you publish it. Only the destination's own pipeline builds the published page, from a full clone of the pushed branch. Never upload a workstation build: it reflects the working tree, not what was pushed (ai-toolbox `ADR-0029`).

| Target | Rendered to | Notes |
|---|---|---|
| `github-pages` | `.github/workflows/dashboard.yml` | Deploys with `actions/deploy-pages`. Needs admin on the token, or Pages enabled once in Settings. |
| `github-pages-daily` | `.github/workflows/dashboard-daily.yml` | Dispatches `github-pages` daily and waits for it. Requires `github-pages`. See below. |
| `gitlab-pages` | `.gitlab/ci/dashboard-pages.yml` | The `pages` job publishes `public/`. Needs Pages enabled and a runner, with git, bash and python3 if it uses a shell executor. |

**The publishing question.** Every project with a remote is asked once whether to publish, and the answer is written down, so it is not asked again. `publish-dashboard.sh decision` reports the state:

```
remote   github github.com github
remote   origin git.example.internal unknown
PENDING  no dashboard-publish.conf: ask whether to publish ...
```

- The forge is guessed from the host: `github.com` is `github`, a host containing `gitlab` is `gitlab`, anything else is `unknown`. A self-hosted GitLab is usually `unknown`, so ask; never guess. Only hosts are printed, never a URL, because a URL can carry a token.
- Exit 1 means a remote exists and there is no conf: ask. It is asked when the layer is scaffolded or migrated, and at the first task-end push of a project that predates the question. On a forge tracker it is never asked (see *Files tracker only*).
- **No:** write `targets = none`, alone, under a comment that dates the answer. `render` then writes nothing, and `render --check` still reports any pipeline an earlier "yes" left deploying.
- **Yes:** follow the steps below.

**Vendor the skill first.** A runner clones the repository and nothing else, so the pipeline runs a copy of this skill tracked inside it, at `skill_dir`. Make and update that copy only with `vendor-skill.sh`, run from the source checkout. It copies the skill as committed and writes `VENDORED.md` beside it, which records the commit, the version and a sha256 for every file (ai-toolbox `ADR-0036`):

```
bash <source>/skills/project-workflow/scripts/vendor-skill.sh --into <repo> --dest tools/project-workflow --write
bash <source>/skills/project-workflow/scripts/vendor-skill.sh --into <repo> --check   # behind or edited? exit 1
bash tools/project-workflow/scripts/vendor-skill.sh --verify                          # in the project's gate
```

Once `skill_dir` is in the conf, `--dest` can be dropped. Never edit the copy: `--verify` fails on any edited, missing or added file, and `--write` refuses to overwrite a local edit unless you pass `--adopt`.

1. **Declare** the targets in `dashboard-publish.conf` at the repository root:
   ```
   targets   = github-pages github-pages-daily gitlab-pages
   skill_dir = skills/project-workflow     # must be inside the repository
   branch    = main
   root      = .ai                         # optional
   expect_shape = sprint_brief             # optional: sprint_brief | numbered_task
   status.github-pages       = UNVERIFIED - never run
   status.github-pages-daily = UNVERIFIED - never run
   status.gitlab-pages       = UNVERIFIED - never run
   ```
   Change a `status.` line only after watching a run succeed, and name that run.
2. **Render:** run `bash skills/project-workflow/scripts/publish-dashboard.sh render` and commit what it writes.
3. **Gate:** add `publish-dashboard.sh render --check` to the project's checks. It exits 1 on any stale, missing or orphaned file.

**The renderer refuses:**
- a `skill_dir` outside the repository, since a runner clones nothing else
- overwriting a CI file it did not generate (pass `--adopt` once to do it deliberately)
- editing an existing `.gitlab-ci.yml`. Add `include: - local: .gitlab/ci/dashboard-pages.yml` yourself.

**Each pipeline runs `publish-dashboard.sh guard`,** which refuses to publish when:
- the clone is shallow (GitLab clones 20 commits by default)
- there is one commit or fewer
- no brief parsed
- git was unavailable
- the shape is not `expect_shape`
- a field the guard reads is missing from the model

The model JSON is never published.

**The daily rebuild.** The page is dated by its build day. GitHub disables a schedule after 60 days without repository activity; re-enable it with `gh workflow enable dashboard-daily.yml`. Scheduled runs start late: ai-toolbox's 00:23 UTC runs start 5 to 6 hours late, which still lands on the same day. The skill ships no GitLab schedule, because a schedule there is a project setting.

## Both corpus layouts

| | sprint-brief | numbered-task |
|---|---|---|
| Status words | `not started`, `in progress`, `blocked`, `completed` | the same, plus `planned`, `ready`, `review`, `cancelled` |
| Criteria | none as checkboxes (`## Verification`) | `## Acceptance criteria` |
| Sprint | the filename | `tasks/TODO.md` headings |
| Backlog | `35.AD_HOC_TASKS.md` | `planning/BACKLOG.md` |
| Dependencies | `**Depends on**:` | not recorded |

The detected layout is recorded as `project.corpus_shape`. Both layouts fill the same payload keys; a key with no data is an empty array, never absent.

`scripts/check-dashboard.sh` proves the reader on the layout a repository does not use: it runs the generator against the sprint-brief fixture in `fixtures/dashboard/`. Run it after re-syncing `dashboard/`.

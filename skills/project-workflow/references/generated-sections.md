# Generated plan and roadmap sections

**Files tracker only.** On a forge `ai_index.py` exits 2 with `not applicable`: the board holds the state.

Read this when scaffolding or adopting the layer, changing a brief's header fields, wiring CI, or resolving a rebase conflict in `20.PLAN.md` or `30.ROADMAP.md`. The rules a project follows are `templates/reference/generated-sections.md`, copied into `.ai/reference/`.

## Why

Every MR that closed a task used to edit the same hand-written lines of `20.PLAN.md` and `30.ROADMAP.md` (a "Currently N bytes" figure, a "Last updated" line, a table row). Open MRs then conflicted on those lines whatever they changed, and each conflict needed a person to rebase. Status now has one home, the task's own brief; the summaries are derived, so an MR edits only its own files.

## The generator

`scripts/ai_index.py`, Python 3.8+, standard library only. It reads `tasks/S###.T###_Name.md` and rewrites only the text between GENERATED markers. A block exists only where its markers do: adding the markers is the opt-in, so a project that has none is untouched.

| Block | File | Content |
|---|---|---|
| `plan-current-sprint` | `20.PLAN.md` | the newest sprint with an open task, and its theme |
| `plan-in-flight` | `20.PLAN.md` | table: every open task (not started, in progress, review, blocked) of an open sprint, with its summary |
| `plan-attention` | `20.PLAN.md` | one bullet per open task whose `**Owner attention**:` is not `none` |
| `plan-recently-completed` | `20.PLAN.md` | the last `recent_sprints` (3) closed sprints, one row each |
| `roadmap-sprint-history` | `30.ROADMAP.md` | table `Sprint \| Dates \| Tasks \| Theme`, one row per sprint |
| `roadmap-archive` | `archive/30.ROADMAP.archive.md` | the rows rolled off the table |
| `last-updated` (inline) | either | the newest `**Updated**:` date of any brief |
| `size` (inline) | either | the file's bytes with its own `size` blocks emptied, for a stated size |

Output is deterministic (sprint order from `sprint_order`, then task number), so a second run changes nothing and two branches that touch different briefs write the same text for a shared block.

**Brief fields it reads** (the first 60 lines, before the first `## `): `**Status**:` (required; its first words), `**Sprint**:`, `**Created**:`, `**Updated**:`, and the optional `**Summary**:` (one sentence, 160 characters at most; absent or empty, the first sentence of `## Goal` is used), `**Owner attention**:` (`none` or `plan approval | close sign-off | decision | credential` and a note) and `**Sprint theme**:` (the row's theme; absent, the first task's summary). Files that are not `S###.T###_Name.md` (for example `*.change-record.md`) are ignored, as is anything in `index.ignore`.

**Statuses.** The schema's words are `not started`, `in progress`, `review`, `blocked`, `completed`, `cancelled`. Read as aliases: `planned`, `ready`, `todo`, `open`, `in review`, `wip`, `waiting`, `done`, `complete`, `closed`, `canceled`, `superseded`, `withdrawn`. A sprint is closed when every non-cancelled task is done. A brief with no readable status is listed as a warning and left out; set `index.strict` to make it an error.

## Commands

```
python3 scripts/ai_index.py generate [--dry-run]   # write the blocks
python3 scripts/ai_index.py check                  # CI gate: exit 1 and print the diff when stale
python3 scripts/ai_index.py repair [FILE...]       # resolve generated-block conflicts during a rebase
python3 scripts/ai_index.py adopt [--write]        # add the markers to a hand-written plan and roadmap
```

`--repo DIR` and `--root DIR` locate the project and its `.ai/` (default from `.ai-layout.json`). Exit codes: 0 ok; 1 stale, over budget, or an unreadable brief under `strict`; 2 usage, malformed config or marker, or not applicable; 3 `repair` needs judgement.

**`repair`** takes the conflict hunks in the files git marks unmerged (or the files you name). A hunk is resolved only when it lies wholly inside a generated block (or differs only inside an inline one); it keeps one side and regenerates, so the result is the same whichever side was kept. If any hunk lies outside a block, or contains a marker line, it exits 3 and changes nothing. A conflict in a brief is real overlapping work and is never "repaired".

**`adopt`** is a dry run unless `--write`. It adds markers under the standard headings (`## Current sprint`, `## In flight`, `## Needs your attention`, `## Recently completed`, `## Sprint history`), says which hand-written text the generator replaces (git keeps it), and moves any hand-written sprint row that no brief covers to `archive/30.ROADMAP.archive.md`, under *Hand-written rows*, so nothing is dropped. It then runs `generate`.

## Size budget and roll-off

Set `index.roadmap_budget_bytes` (and `plan_budget_bytes`) in `.ai-workflow.json`. The counted size is the file with its `size` blocks emptied. When the roadmap exceeds its budget, `index.rolloff` decides:

- `archive` (default): the oldest **closed** sprints leave the table, one at a time, until it fits. Their rows go to `archive/30.ROADMAP.archive.md` (created on demand, generated block) and a pointer line stays under the table. Open sprints never roll off. A sprint already in the archive stays there, so the archive only grows.
- `shorten`: the oldest closed rows stay in the table with their theme cut to a link, so no second file exists.
- `off`: nothing moves; `check` fails when the file is over.

When nothing is left to roll off, or the plan file is over its budget, `check` fails and names the file and sizes. Never raise a budget to fit (`templates/reference/size-budgets.md`).

## Config: `.ai-workflow.json`

Optional, at the repository root, with the defaults below. An unknown section or key, or a wrong type, is an error, never ignored.

```json
{
  "index": {
    "sprint_order": "desc", "plan_budget_bytes": null, "roadmap_budget_bytes": null,
    "rolloff": "archive", "recent_sprints": 3, "summary_max_chars": 160,
    "strict": false, "ignore": ["*.change-record.md"]
  },
  "fast_lane": {
    "enabled": false, "allow": ["<root>/**"], "deny": ["<root>/decisions/**"],
    "protected": [], "plan_mrs": "excluded",
    "blocking_labels": ["risk::high", "hold"], "claim_label": "docs-only"
  },
  "author_repair": {
    "enabled": false, "authorized_by": "", "max_rebases": 3,
    "max_bot_exchanges_per_hour": 5, "pause_label": "agents::paused", "max_job_retries": 1
  }
}
```

`fast_lane` and `author_repair` are specified in `agent-mr-flow.md`. Both are off by default, and `author_repair.enabled` is refused without `authorized_by`.

## Wiring it into CI

Copy `assets/ci/ai-index.gitlab-ci.yml` or `assets/ci/ai-index.github-actions.yml`. Both run `ai_index.py check` (and the docs-only guard) on merge requests and **commit nothing**. A bot commit on the default branch would need a credential that can push a protected branch, and would move that branch under every open MR, which is the churn this removes. The job needs the scripts inside the repository: `scripts/vendor-skill.sh --into <repo> --write` copies them. Locally, `generate` before each commit; a pre-commit hook is optional.

## What it does not do

It does not decide a task's status, check that a brief is accurate, or merge anything. It does not read git (so no commit counts: they would change on every merge and make every block stale). It does not touch the dashboard's inputs: the generated sprint table keeps `Sprint | Dates | … | Theme` and the dashboard's parser reads it (`check-index.sh` proves it).

# Reference: task ids and lifecycle

Read this when creating or promoting a task.

## Task ids

```
S002.T004_ShortName.md
└┬┘ └┬┘  └────┬────┘
sprint task   short PascalCase or hyphenated name
```

- **`S###`** is the sprint, numbered sequentially and never reused.
- **`T###`** is the task, numbered sequentially within its sprint and reset to `001` at each new sprint.
- Sprint names live in `30.ROADMAP.md`, not in each brief.

Generate a brief with `scripts/new-artifact.sh --kind task`; never copy one.

## Status

The status is one of `not started`, `in progress`, `review`, `blocked`, `completed`, `cancelled`. A project's own template may add states, and its header is then authoritative.

**The brief's `**Status**:` line is the only place a task's state is written.** Start it with one of those words. `20.PLAN.md` and `30.ROADMAP.md` are generated from it (`generated-sections.md`): closing a task is editing its brief and running `ai_index.py generate`, never editing the plan or roadmap by hand. Where agent-watch is loaded, each session's end on the task, its close included, also records the session's `**Cost**:` and `**Agents**:` lines through `brief_cost.py record` (`session-rules.md`, *Ending*); `check-artifact.sh` notes a completed brief without them as "no cost recorded" and still passes.

**On a branch that takes merge requests only, a task closes in its own merge request.** Its last commit sets the brief to `completed`, so the merge completes it; `review` is for a task waiting on the owner with no merge request yet. A follow-up merge request only to close a brief is for a task merged without that line.

## Promoting an ad-hoc item

1. Create the task brief.
2. Move the entry from `35.AD_HOC_TASKS.md` "Open" to "Resolved", with a one-line link to the brief.
3. Leave the facts in one place only: the brief.

## On a forge

When `tracker.conf` names `gitlab` or `github` (`reference/tracker.md`):
- The task id is the issue number; the sprint is its milestone.
- The status is the issue's state plus one `status::` label.
- Promoting an ad-hoc item is relabelling its issue `type::task` and giving it a milestone.
- The body is still generated and checked as a file first, then pasted.

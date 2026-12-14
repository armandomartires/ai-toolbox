# Reference: generated sections of the plan and roadmap

Read this before editing `20.PLAN.md` or `30.ROADMAP.md`, or before closing a task. Files tracker only; on a forge the board holds this state.

**A task's status has one home: its own brief.** The summaries of it are derived by `ai_index.py` (in project-workflow's `scripts/`), in one of two modes.

**View** (no `GENERATED` marker in the plan or roadmap): the summaries are never committed. `python3 <skill dir>/scripts/ai_index.py show` prints them; `show plan-in-flight` prints one. Close a task in its brief only, and never paste `show`'s output into the files. `check` validates the briefs: a readable status, a short summary, a known `**Owner attention**:` word. The rules below that name markers do not apply.

**Hand-written tables** (a plan or roadmap kept by hand, from before either mode): leave them while adopting, add and close each task's row by hand in the task's own commit, and name a task that converts the files to view mode; once it lands, the view rules apply.

**Committed blocks**: those parts are written into the files between markers:

```
<!-- GENERATED:plan-in-flight START -->
…written by the generator…
<!-- GENERATED:plan-in-flight END -->
```

## Rules

1. **Never edit between the markers.** Change the brief (its `**Status**:` line, `**Summary**:`, `**Owner attention**:`), then run `python3 <skill dir>/scripts/ai_index.py generate`. Text outside the markers stays hand-written.
2. **Close a task in its brief only.** Do not touch the plan or roadmap by hand to say it is done; generate them. Two branches that close different tasks then edit different files and rebase cleanly.
3. **A conflict inside a generated block is resolved by regenerating, never by merging text.** During the rebase run `ai_index.py repair`, `git add` what it names, and continue. It refuses a conflict outside a block (exit 3): that needs a person.
4. **CI runs `ai_index.py check`** and fails a stale block. No bot commits to the default branch to fix it.
5. **Status words** open a brief's `**Status**:` line: `not started`, `in progress`, `review`, `blocked`, `completed`, `cancelled`. Aliases (`planned`, `in review`, `done`, `closed`) are read too; an unreadable line is reported.
6. **Over budget:** the oldest closed sprint rows move to `archive/30.ROADMAP.archive.md` by themselves. Never raise a budget to fit (`size-budgets.md`).

Blocks, config keys (`.ai-workflow.json`), the docs-only fast lane and the author-rebase rule are specified in project-workflow's `references/generated-sections.md` and `references/agent-mr-flow.md`.

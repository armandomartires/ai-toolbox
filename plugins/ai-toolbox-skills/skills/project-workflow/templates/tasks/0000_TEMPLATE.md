<!-- Rendered by ai-toolbox's scripts/sync-templates.sh. Shape is owned by
     ai-toolbox's skills/project-workflow/schemas/task.md (its ADR-0027).
     In ai-toolbox, edit the schema and re-render; tests/validate.sh fails on
     drift. A copy in another repository is not regenerated or checked there. -->

# S###.T###_Name

<!-- FILL: Status is one of: not started, in progress, review, blocked, completed,
     cancelled. Applies to: components and environment. Points is optional (an
     extra `**Points**:` line after Depends on). Depends on: task ids, or none.
     Cost is written at each session's end wherever agent-watch is loaded, from
     its cost tool through `scripts/brief_cost.py record`, which keeps one record
     per session and writes the sum (ADR-0078); without agent-watch there is no
     line, never a $0 one. An estimate at list prices, not the bill (ADR-0070):
     an extra line after Summary,
     `**Cost**: $4.10 est. · 1.24M tok · opus-5-5 $2.90 · list prices 2026-11-03`.
     Agents is written beside it the same way, one entry per agent type:
     `**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.23M tok · $2.40 · sonnet-5-5 · 3m46s`
     (entries joined by `; `; a mix is `sonnet-5-5 ×2, opus-5-5 ×1`, `$—` unpriced,
     `$1.10+` partly priced, `none` for no agents). A Cost line may end
     `· 40k tok unpriced · list prices <date>`, a model amount and then the total
     may end `+` (a lower bound), and an empty session is `$0.00 est. · 0 tok · list prices <date>`.
     Under them, one `<!-- cost session <id>: … -->` record per session: leave them to the script.
     Status is the one home of the task's state: `20.PLAN.md` and `30.ROADMAP.md`
     are generated from it, so start the line with one of those words and never
     repeat the state there (`../reference/generated-sections.md`). Summary is the
     one sentence (160 characters at most) the generated rows show; leave it empty
     to use the Goal's first sentence. -->

**Status**: not started
**Sprint**: `S###_SprintName`
**Created**: YYYY-MM-DD
**Updated**: YYYY-MM-DD
**Applies to**:
**Depends on**: none
**Summary**:

## Goal

<!-- FILL: One to three sentences: what changes, and why now. Link the item in
     `../35.AD_HOC_TASKS.md` or `../30.ROADMAP.md` it closes. -->

## Inputs

<!-- FILL: One row per artifact this task reads, so it can start cold. Verify each
     state before starting (`../reference/session-handover.md`). -->

| Artifact | Expected state |
|---|---|
| | |

## Plan

<!-- FILL: Numbered steps, one action each, written before starting. Record a
     deviation under Verification; do not rewrite the plan. -->

1.

## Acceptance criteria

<!-- FILL: A checklist of conditions a reader can verify, written before starting. The
     unattended run refuses a brief without them (ADR-0066). -->

- [ ]

## Verification

<!-- FILL: What you observed, quoted. For new behaviour, all three items below. -->

1. Test suite: `command` → `result`
2. Fails when reverted: the new test, run against the reverted change, fails for the expected reason
3. Manual or measured check, if a test cannot show it

## Outputs / handover

<!-- FILL: Written after the work: what each changed artifact now holds. Next: one line. -->

| Artifact | End state |
|---|---|
| | |

Next:

## Status notes

<!-- FILL: Only if the work differed from the plan: what differed, and any blocker. -->

---
kind: task
framework: project-workflow
id_placeholder: S###.T###_Name
sprint_placeholder: S###_SprintName
date_placeholder: YYYY-MM-DD
superseded: Preconditions, Dependencies, Expected result
allow_extra: true
filename_pattern: tasks/{id}.md
title_pattern: {id}
max_lines: 80
close_fields: Cost, Agents
close_hint: where agent-watch is loaded, record them at each session's end with its cost tool and scripts/brief_cost.py (ADR-0078); without it the cost stays unknown, never $0
---

# The hybrid brief (ADR-0066 clause 4): project-workflow's identification
# fields and sections, plus a required Acceptance criteria that an unattended
# run checks for. One task, one module (ADR-0033 in ai-toolbox):
# identification first, then the procedure, then the record. Git is the record of commits: the commit
# subject carries the task id, so no hash is written here. The bold fields
# are the ones the dashboard reads (references/dashboard.md) and the ones
# scripts/ai_index.py generates the plan and roadmap summaries from.

!preamble
!standard
Status is one of: not started, in progress, review, blocked, completed,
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
to use the Goal's first sentence.
!body
**Status**: not started
**Sprint**: `{sprint}`
**Created**: {date}
**Updated**: {date}
**Applies to**:
**Depends on**: none
**Summary**:

## Goal
!phase before
!required true
!terse
what changes, and why now
!standard
One to three sentences: what changes, and why now. Link the item in
`../35.AD_HOC_TASKS.md` or `../30.ROADMAP.md` it closes.
!literal
Write 1-3 sentences: (1) what will change, (2) why now, (3) the
`35.AD_HOC_TASKS.md` or `30.ROADMAP.md` item it closes, or "none".

## Inputs
!phase before
!required true
!terse
every artifact consumed, with its expected state
!standard
One row per artifact this task reads, so it can start cold. Verify each
state before starting (`../reference/session-handover.md`).
!literal
One row per file, document or tool this task reads. Expected state is
specific: a version, a size, a passing suite. Check it before you start.
!body
| Artifact | Expected state |
|---|---|
| | |

## Plan
!phase before
!required true
!terse
numbered steps, written before starting
!standard
Numbered steps, one action each, written before starting. Record a
deviation under Verification; do not rewrite the plan.
!literal
Number the steps, one action each, before you start. If the plan changes,
leave it and record the difference under Verification.
!body
1.

## Acceptance criteria
!phase before
!required true
!terse
checkable conditions that make the task done
!standard
A checklist of conditions a reader can verify, written before starting. The
unattended run refuses a brief without them (ADR-0066).
!literal
Write one checkbox line per condition that must be true when you finish.
Each one must be checkable by running a command or reading a file.
!body
- [ ]

## Verification
!phase after
!required true
!terse
the proof, including the fails-when-reverted check
!standard
What you observed, quoted. For new behaviour, all three items below.
!literal
Answer each item with the real output. Never write "passed" alone.
!body
1. Test suite: `command` → `result`
2. Fails when reverted: the new test, run against the reverted change, fails for the expected reason
3. Manual or measured check, if a test cannot show it

## Outputs / handover
!phase after
!required true
!terse
end state of every changed artifact, and where the next task starts
!standard
Written after the work: what each changed artifact now holds. Next: one line.
!literal
After the work, one row per file created or changed. Then replace the text
after "Next:" with the state the next task starts from.
!body
| Artifact | End state |
|---|---|
| | |

Next:

## Status notes
!phase after
!required false
!standard
Only if the work differed from the plan: what differed, and any blocker.
!literal
Leave empty if the work went to plan. Otherwise: what differed, and why.

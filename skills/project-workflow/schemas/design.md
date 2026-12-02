---
kind: design
framework: project-workflow
title_placeholder: <title>
filename_pattern: docs/design/{name}-brief.md
filename_root: repo
title_pattern: Design brief — {title}
superseded: How success is recognised
allow_extra: true
max_lines: 150
lock_fields: status, accepted_by, accepted_on
---

# The design brief of skills/design-flow and loops/design-brief (ADR-0069).
# Its filename is relative to the REPOSITORY root, not to .ai/ like every other
# kind: a brief is a what-is document and lives in docs/design/ (ADR-0069).
# Rendered into skills/design-flow/templates/brief.md by scripts/sync-templates.sh.
# `## How success is recognised` was the free-text criterion of the first
# template; `## Acceptance criteria` replaces it, so that heading now fails.
# The two briefs written to that shape are checked against the frozen
# tests/legacy-schemas/design-v1.md from a closed list (tests/check-planning.py).
# Complete means accepted here, not a status line reading done: the two
# after-the-work sections below must then be filled.

!frontmatter
!body
# The lock fields. Left empty by step 4; filled by step 7 of
# loops/design-brief/ on acceptance only, then committed by git-ops.
# The COMMIT is the lock, not these fields: a field can be flipped by the
# next agent to open this file; a commit cannot be altered without a
# visible history rewrite. A locked brief is never edited: a change is a new
# brief whose `supersedes:` names this one (ADR-0069).
status:        # empty | accepted
accepted_by:   # who accepted it: a person, never an agent
accepted_on:   # YYYY-MM-DD
supersedes:    # path of the accepted brief this one replaces, if any

## Problem
!phase before
!required true
!terse
the problem, not a solution
!standard
Stated as a problem, not a solution. From step 1, human-confirmed.

## Constraints
!phase before
!required true
!terse
each constraint, hard or assumed
!standard
Each marked hard (a real requirement) or assumed (nobody confirmed it). The
distinction is load-bearing: it is what lets ideation escalate usefully when
the constraint set turns out over-specified.
!body
| Constraint | Hard or assumed | Source |
|------------|-----------------|--------|
|            |                 |        |

## Out of scope
!phase before
!required true
!terse
what this brief declines
!standard
From step 1, plus anything the critique raised that this brief declines.
Cheaper to state here than to defend repeatedly.

## Acceptance criteria
!phase before
!required true
!terse
testable criteria, each with a priority and a measurement
!standard
The observations that would settle it, one row each, not a feeling. Give each
an id (AC-1, AC-2, ...), written as Given / When / Then or as a statement a
check can decide, a priority (must, should or later) and how it is measured.
Task briefs cite these ids, and `check-trace.py` fails a must no task covers.
!body
| ID (AC-1…) | Given / When / Then, or a checkable statement | Priority: must / should / later | Measured by |
|------------|-----------------------------------------------|---------------------------------|-------------|
|            |                                               |                                 |             |

## Phasing
!phase before
!required false
!terse
which criteria arrive in which phase
!standard
Required only when the work runs past one sprint; delete the section
otherwise. Each phase names the criteria it delivers and the observation that
says it is done.
!body
| Phase | Criteria delivered | Done when |
|-------|--------------------|-----------|
|       |                    |           |

## Chosen approach
!phase before
!required true
!terse
what is built, and the commitment that makes it the choice
!standard
What is being built, and the load-bearing commitment that makes it the
choice: usually the same commitment that distinguished it from the
alternatives.

### Load-bearing commitments
!phase before
!required true
!terse
each commitment, numbered, and what a rewrite would cost
!standard
One row per commitment the design cannot give up without becoming another
design. Number them C1, C2, ...: decomposition writes one ADR per commitment.
State what the brief rewrites if the commitment proves wrong.
!body
| ID (C1…) | Commitment | Rewrite if wrong |
|----------|------------|------------------|
|          |            |                  |

## Rejected alternatives
!phase before
!required true
!terse
each rejected option and why
!standard
Not a courtesy. A brief recording only the winner invites the discarded
options to be re-proposed by the next reader.
!body
| Alternative | Load-bearing difference | Why rejected |
|-------------|------------------------|--------------|
|             |                        |              |

## Assumptions
!phase before
!required true
!terse
each assumption, verified or unverified
!standard
From step 1 and from the critique's obligation 2. An unverified assumption
about external state decays without anyone touching it, so the marking matters
more than the wording. Each unverified one is queued in `35.AD_HOC_TASKS.md`
at decomposition.
!body
| Assumption | Verified or unverified | If wrong |
|------------|------------------------|----------|
|            |                        |          |

## Accepted costs
!phase before
!required true
!terse
what the critique found and the design accepts
!standard
What the critique found that this design accepts anyway, and why. A known
accepted cost is a decision; an unrecorded one is a defect waiting to be
discovered.

## Open questions
!phase before
!required true
!terse
what implementation decides
!standard
Anything deliberately left for implementation to decide. Naming a gap is not
the same as leaving one silently: the production stage reads this brief
without editing it, so an unnamed gap becomes an implementation guess. Write
"none" if there are none.

## Verification against the constraints (step 5)
!phase after
!required true
!terse
the design checked against each hard constraint
!standard
Written at step 5, after the critique and the reader test: each hard
constraint, and whether the chosen approach meets it. Empty on an accepted
brief means the check never happened.

## Decided at step 6
!phase after
!required true
!terse
what the human decided on seeing the brief
!standard
Written at step 6: what the human decided on seeing the brief and the reader
test's questions: changes asked for, open questions closed, the acceptance. Empty on
an accepted brief means nobody recorded the decision.

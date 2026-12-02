---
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
---

<!-- Rendered by ai-toolbox's scripts/sync-templates.sh. Shape is owned by
     ai-toolbox's skills/project-workflow/schemas/design.md (its ADR-0027).
     In ai-toolbox, edit the schema and re-render; tests/validate.sh fails on
     drift. A copy in another repository is not regenerated or checked there. -->

# Design brief — <title>

## Problem

<!-- FILL: Stated as a problem, not a solution. From step 1, human-confirmed. -->

## Constraints

<!-- FILL: Each marked hard (a real requirement) or assumed (nobody confirmed it). The
     distinction is load-bearing: it is what lets ideation escalate usefully when
     the constraint set turns out over-specified. -->

| Constraint | Hard or assumed | Source |
|------------|-----------------|--------|
|            |                 |        |

## Out of scope

<!-- FILL: From step 1, plus anything the critique raised that this brief declines.
     Cheaper to state here than to defend repeatedly. -->

## Acceptance criteria

<!-- FILL: The observations that would settle it, one row each, not a feeling. Give each
     an id (AC-1, AC-2, ...), written as Given / When / Then or as a statement a
     check can decide, a priority (must, should or later) and how it is measured.
     Task briefs cite these ids, and `check-trace.py` fails a must no task covers. -->

| ID (AC-1…) | Given / When / Then, or a checkable statement | Priority: must / should / later | Measured by |
|------------|-----------------------------------------------|---------------------------------|-------------|
|            |                                               |                                 |             |

## Phasing

<!-- FILL: Required only when the work runs past one sprint; delete the section
     otherwise. Each phase names the criteria it delivers and the observation that
     says it is done. -->

| Phase | Criteria delivered | Done when |
|-------|--------------------|-----------|
|       |                    |           |

## Chosen approach

<!-- FILL: What is being built, and the load-bearing commitment that makes it the
     choice: usually the same commitment that distinguished it from the
     alternatives. -->

### Load-bearing commitments

<!-- FILL: One row per commitment the design cannot give up without becoming another
     design. Number them C1, C2, ...: decomposition writes one ADR per commitment.
     State what the brief rewrites if the commitment proves wrong. -->

| ID (C1…) | Commitment | Rewrite if wrong |
|----------|------------|------------------|
|          |            |                  |

## Rejected alternatives

<!-- FILL: Not a courtesy. A brief recording only the winner invites the discarded
     options to be re-proposed by the next reader. -->

| Alternative | Load-bearing difference | Why rejected |
|-------------|------------------------|--------------|
|             |                        |              |

## Assumptions

<!-- FILL: From step 1 and from the critique's obligation 2. An unverified assumption
     about external state decays without anyone touching it, so the marking matters
     more than the wording. Each unverified one is queued in `35.AD_HOC_TASKS.md`
     at decomposition. -->

| Assumption | Verified or unverified | If wrong |
|------------|------------------------|----------|
|            |                        |          |

## Accepted costs

<!-- FILL: What the critique found that this design accepts anyway, and why. A known
     accepted cost is a decision; an unrecorded one is a defect waiting to be
     discovered. -->

## Open questions

<!-- FILL: Anything deliberately left for implementation to decide. Naming a gap is not
     the same as leaving one silently: the production stage reads this brief
     without editing it, so an unnamed gap becomes an implementation guess. Write
     "none" if there are none. -->

## Verification against the constraints (step 5)

<!-- FILL: Written at step 5, after the critique and the reader test: each hard
     constraint, and whether the chosen approach meets it. Empty on an accepted
     brief means the check never happened. -->

## Decided at step 6

<!-- FILL: Written at step 6: what the human decided on seeing the brief and the reader
     test's questions: changes asked for, open questions closed, the acceptance. Empty on
     an accepted brief means nobody recorded the decision. -->

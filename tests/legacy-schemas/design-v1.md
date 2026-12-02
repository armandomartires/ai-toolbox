---
kind: design
framework: project-workflow
title_placeholder: <title>
filename_pattern: docs/design/{name}-brief.md
filename_root: repo
title_pattern: Design brief — {title}
allow_extra: true
lock_fields: status, accepted_by, accepted_on
---

# v1 (ADR-0069): the shape of skills/design-flow/templates/brief.md before
# schemas/design.md replaced it. FROZEN: nothing renders this and it is never
# edited. It exists so the two briefs locked to that shape stay checked
# unedited, from the closed list LEGACY_DESIGN_BRIEFS in tests/check-planning.py.
#
# Differences from the current schema: a free-text `## How success is
# recognised` instead of `## Acceptance criteria`; `## Accepted costs` and
# `## Open questions` optional; no budget; no step-5 or step-6 section is
# required (task-compass's brief carries both, `## Decided at step 6` first,
# so the step-6 heading is left to allow_extra and the step-5 one is the last
# optional section); no `### Load-bearing commitments`.

!frontmatter
!body
status:        # empty | accepted
accepted_by:   # who accepted it: a person, never an agent
accepted_on:   # YYYY-MM-DD

## Problem
!phase before
!required true
!standard
Stated as a problem, not a solution.

## Constraints
!phase before
!required true
!standard
Each marked hard or assumed.

## Out of scope
!phase before
!required true
!standard
What this brief declines.

## How success is recognised
!phase before
!required true
!standard
The observation that would settle it. Not a feeling.

## Chosen approach
!phase before
!required true
!standard
What is being built, and the load-bearing commitment that makes it the choice.

## Rejected alternatives
!phase before
!required true
!standard
Each rejected option and why.

## Assumptions
!phase before
!required true
!standard
Each assumption, verified or unverified.

## Accepted costs
!phase before
!required false
!standard
What the critique found and the design accepts anyway.

## Open questions
!phase before
!required false
!standard
Anything deliberately left for implementation to decide.

## Verification against the constraints (step 5)
!phase before
!required false
!standard
The design checked against each hard constraint.

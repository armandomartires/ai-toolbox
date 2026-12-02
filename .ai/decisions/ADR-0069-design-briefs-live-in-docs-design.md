# ADR-0069 — Design briefs live in docs/design and are never edited

**Status**: accepted 2026-12-02 by the human, as written
**Date**: 2026-11-24
**Sprint / task**: `S019.T005`

## Context

The design-flow review of 2026-11-24 found that an accepted design brief had no checked shape and no stated home. `skills/design-flow/templates/brief.md` was written by hand, nothing validated a brief, and the only two briefs ever locked (`docs/design/ansible-ops-brief.md`, `docs/design/task-compass-ai-planning-brief.md`) differ from each other in section order. Where the brief goes was agreed per run in step 1. `mods/*/DEVELOPING.md` and `docs/development/mod-workflow.md` already point at `docs/design/`. One brief was also changed in place after acceptance (Amendment 1 of the task-compass brief, `ADR-0068`), so "locked" had no meaning beyond a convention.

## Decision

1. **A brief lives at `docs/design/<slug>-brief.md`.** It is a what-is document: it says what was designed and why, which is `docs/`'s job. `.ai/` holds why-now and what-next (`.ai/00.CONVENTIONS.md`), so the brief's schema filename is relative to the repository root, unlike every other kind's.
2. **A locked brief is never edited.** Any change is a new brief with `supersedes: <path>` in its frontmatter, naming an existing brief whose `status` is `accepted`. Amendment 1 of the task-compass brief stays as history and is not a precedent.
3. **The brief's shape is owned by `skills/project-workflow/schemas/design.md`.** It checks the lock fields in frontmatter, a 150-line budget, testable acceptance criteria, numbered commitments, and the step-5 and step-6 sections that an accepted brief must fill. design-flow's `templates/brief.md` is rendered from it by `scripts/sync-templates.sh` (`ADR-0027`); never edit the template.
4. **The two locked briefs are checked against `tests/legacy-schemas/design-v1.md`,** the frozen shape they were written to, from a closed list (`LEGACY_DESIGN_BRIEFS` in `tests/check-planning.py`). The list never grows: a new brief in that shape fails `design`.
5. **An accepted brief feeds project-workflow's decompose step** (`skills/project-workflow/references/decompose.md`). It writes one ADR per commitment, task briefs whose criteria cite `AC-n`, a roadmap row, and `35.AD_HOC_TASKS.md` entries for open questions and unverified assumptions. The ADRs it generates are `proposed`; an agent's text is not the human's acceptance.

## Alternatives considered

- **`.ai/designs/<slug>.md`.** Rejected. It matches the other kinds' `.ai/`-relative filenames and would need no `filename_root`. But a brief describes what a component is and why, which is a what-is document by the governing rule, and the existing pointers and both locked briefs already sit in `docs/design/`. Moving them would rewrite locked files; leaving them would split one kind across two places.
- **A legacy list that grows with each brief written to an older shape.** Rejected: it turns the frozen schema into a standing exemption. The list is closed at the two briefs that exist.
- **Amend a locked brief in place with a numbered Amendment.** Rejected: the lock is the commit, and an edit under an accepted `status` leaves a record whose acceptance no longer covers its text. A new brief that supersedes it keeps both readable.
- **Keep the lock in the commit only, not in the frontmatter.** Rejected: the commit is the lock, but a reader of the file needs the fields to say who accepted it, and the gate can prove they are never half-filled.

## Consequences

- Easier: a brief is checked like every other artifact, and design-flow's template cannot drift from the shape the gate enforces. A reader of a brief knows it is complete when `status` is `accepted` and both after-the-work sections are written. Decomposition has fixed ids (`AC-n`, `C#`) to trace.
- Harder: a one-line correction to an accepted brief is now a new brief that names its predecessor. The schema engine, `artifact_lib.py`, gains frontmatter handling that every planning gate shares. A change to the brief's shape is a change to the schema and a re-render, never a template edit.
- Ruled out: editing `docs/design/ansible-ops-brief.md` or `docs/design/task-compass-ai-planning-brief.md` to bring them to the current shape; they stay as accepted.

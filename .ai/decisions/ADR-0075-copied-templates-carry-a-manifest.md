# ADR-0075 — A project's copied templates carry a manifest and update three-way

**Status**: accepted
**Date**: 2026-12-13
**Sprint / task**: `S020.T010_TemplateUpdate`

## Context

`project-workflow` copies its templates into a project's `.ai/` and never touches them again (`templates/reference/skill-maintenance.md`). So a skill release, such as `ADR-0073`'s session rules, reaches no existing project by itself. `vendor-skill.sh` (`ADR-0036`) refreshes only the copy a project vendors to publish its dashboard (`SKILL.md`, `scripts/`, `dashboard/`, ...), never `.ai/reference/` or the other copied templates. Nothing can tell a project's edited template from a stale one.

## Decision

1. **Scaffolding writes `<root>/.templates.lock`**: the skill version and source commit, then one line per copied template with its path and the sha256 it had when copied.
2. **`update-templates.sh`** (a `project-workflow` script) compares, per file, the locked hash (base), the project's file (local) and the released template (new):
   - local equals base, new differs: update it, and the lock;
   - local differs from base, new equals base: a local change, kept;
   - both differ: a conflict, never merged; the new version is written beside it as `<file>.new`, and the run exits 1 naming it;
   - a file with no lock line (a project scaffolded before this): adopt by hash. It equals some released version: treated as unedited; otherwise a conflict.
   `--check` writes nothing and exits 1 when anything is behind or in conflict; `--write` applies. It never deletes a file.
3. **Files the project owns are not templates here**: `20.PLAN.md`, `30.ROADMAP.md`, `35.AD_HOC_TASKS.md` and every filled artifact; only `00.CONVENTIONS.md`, `reference/` and the empty templates are managed.
4. **The principle stands**: a release still changes no project. The project's own agent runs the update, as one task in that project.

## Alternatives considered

- **Extend `vendor-skill.sh`.** Rejected: it copies a whole skill into a CI path and refuses a copy with local edits; templates are expected to be edited.
- **Overwrite and let git show the diff.** Rejected: the owner asked that local changes are never overwritten silently.
- **Symlink the templates.** Rejected by the skill's own rule: a project owns its layer.

## Consequences

- An update becomes a checked, repeatable step that leaves local edits visible as conflicts.
- Projects scaffolded before the lock get one adoption run that may report every edited file as a conflict.

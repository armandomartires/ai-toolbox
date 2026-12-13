# Reference: maintaining this skill

Read this only when improving the `project-workflow` skill itself.

- **Where it lives.** The skill is maintained in the `ai-toolbox` repository at `skills/project-workflow/` and deployed by its `scripts/install.sh`.
- **Schemas own the shapes.** The `tasks/`, `decisions/` and `reviews/` templates are generated from `schemas/` by ai-toolbox's `scripts/sync-templates.sh` (ADR-0027). To change one, edit the schema, re-run the script, and commit both.
- **Templates are copied, never symlinked.** A scaffolded project owns its layer, and a release changes no project by itself. Scaffolding records the copies in `<root>/.templates.lock`; the project's own agent brings them up to a release with `scripts/update-templates.sh --into <repo> --check`, then `--write`, as one task in that project. It updates unedited copies, keeps local changes, and writes a conflict beside the file as `<file>.new` (ADR-0075).
- **A template change is recorded.** After changing `00.CONVENTIONS.md`, `reference/` or an empty template, run `scripts/update-templates.sh --record-hashes` and commit `scripts/template-hashes.txt` with it: a project still on the old text is then adopted as unedited. ai-toolbox's gate checks this.
- **Improvements flow back.** Bring improvements found in another project back to this skill. Don't edit an already-scaffolded project unless asked.
- **Versioning.** Every content change bumps `SKILL.md`'s `metadata.version` in the same commit. A change to how artifacts are produced is a major bump.

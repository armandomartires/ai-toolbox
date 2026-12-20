# project-workflow — what each release asks of adopted projects

Newest first. Every entry ends with one `Adopted projects:` line: the one
thing a project that adopted the session model does to catch up, or `nothing
to do`. A release changes no project by itself (ADR-0075 clause 4); the start
check (`doctor.sh`) warns `templates: behind` when a project's copied templates
are older than the running release, and `vendored:` when its vendored copy is.

Catching up is one task in the project, never a hand edit:

```
bash $PW/update-templates.sh --into . --write
bash $PW/vendor-skill.sh --into . --dest <its vendored path> --write   # only if it vendors one
```

While the rollout is in progress, template changes are held on master and
released together: a version bump that changes a template is a release.

Earlier releases: git history of `skills/project-workflow/SKILL.md`.

## 13.9.0 — 2026-12-20 (S019.T068)

- A brief's `**Cost**:` and `**Agents**:` lines (ADR-0070) are recorded at each session's end
  on the task wherever agent-watch is loaded (0.17.0 and later, its `cost` tool):
  `scripts/brief_cost.py record <brief>` takes the tool's answer, keeps one
  `<!-- cost session … -->` record per session and writes their sum, takes off what the same
  session recorded on another brief, and replaces a session recorded twice (ADR-0078 in
  ai-toolbox). `pm_briefs.py` gains the writers `format_cost`, `format_agents` and the sums.
- `check-artifact.sh` on a completed brief without the lines passes and prints
  `note: no cost recorded`; the schema names them in `close_fields`.
- `session-rules.md` (*Ending*, step 1) and `task-lifecycle.md` say when; the task template's
  guidance says how.

Adopted projects: run `update-templates.sh --into . --write` (session-rules.md, task-lifecycle.md
and the task template changed), and `vendor-skill.sh` if the project vendors the skill.

## 13.8.1 — 2026-12-19 (S019.T063)

- `ai_index.py adopt --view` names the script by its path relative to `--repo` in the
  pointer lines it writes (the vendored path in a project that vendors the skill); outside
  the repository it keeps `scripts/ai_index.py`. A pointer with any path counts as the
  pointer, so a second run is a no-op and an old one is rewritten.

Adopted projects: nothing to do; a project that adopted view mode re-runs `python3 <its ai_index.py> adopt --view --write` to correct a pointer that names a missing path.

## 13.8.0 — 2026-12-18 (S019.T059, ADR-0077)

- The Pi session adapter: `adapters/pi/session-model.ts`, a Pi extension that runs
  `adapters/claude-code/session-start.sh` on `session_start`, hands its text to the first
  user-typed prompt as a hidden message, and runs `session-end.sh` on quit. Pi is a client
  for skills and this adapter only. `scripts/install.sh --client pi` writes it as
  `~/.pi/agent/extensions/project-workflow-session.ts`. Tested with Pi 1.10.0; `node --test`
  covers it outside the gate.
- `session-rules.md` names Pi's adapter.

Adopted projects: `update-templates.sh --into . --write`, and re-vendor a vendored copy to carry the adapter.

## 13.7.2 — 2026-12-14 (S019.T052)

- The pre-push check (`adapters/claude-code/pre-push.sh`) runs `doctor.sh
  --full` in the folder the push names (`cd <path> &&`, `git -C <path>`), not
  in the session's folder, the desktop app's worktree.

Adopted projects: re-vendor a vendored copy; the templates are unchanged.

## 13.7.1 — 2026-12-14 (S019.T051)

- `doctor.sh` names a vendored copy by its repository path when the repository
  is under `$HOME`, and no longer takes ai-toolbox's own source for one there.

Adopted projects: re-vendor a vendored copy; the templates are unchanged.

## 13.7.0 — 2026-12-14 (S019.T050)

- `worktree.sh list` marks a desktop-app worktree (`.claude/worktrees/<slug>`)
  as an expected start, not NESTED; `remove <slug>` finds it by name.
- `doctor.sh`: a stale copy vendored in the repository is `FIX (agent)`
  (`vendored:`); a project whose copied templates are behind gets one
  `templates:` warning naming the catch-up command.
- Templates: `session-rules.md` (archiving a session does not remove its app
  worktree; a brief is `completed` in its own merge request) and
  `task-lifecycle.md` (the same rule).

Adopted projects: run `update-templates.sh --into . --write`, and re-vendor a vendored copy.

## 13.6.4 — 2026-12-14 (S019.T047)

- Every task writes and commits its handover, adapter or not.
- Template: `session-rules.md`. The scaffold's `AGENTS.md` Sessions sentence changed.

Adopted projects: run `update-templates.sh --into . --write`, re-vendor a vendored copy, and replace `AGENTS.md`'s Sessions sentence with the scaffold's.

## 13.6.3 — 2026-12-14 (S019.T041)

- `doctor.sh` skips a synced plugin that is only available to install.

Adopted projects: nothing to do.

## 13.6.2 — 2026-12-14 (S019.T040)

- The start check counts the skill's source template as its session rules (ai-toolbox only).

Adopted projects: nothing to do.

## 13.6.1 — 2026-12-14 (S019.T039)

- The start check names `session-rules.md` only where it exists.

Adopted projects: nothing to do.

## 13.6.0 — 2026-12-14 (S019.T038)

- The pilot's findings: `session.gate` as a list, `session.branch_tool`, the
  `copies` and `main checkout` warnings, the app-worktree note.
- Templates: `session-rules.md`, `generated-sections.md`.

Adopted projects: run `update-templates.sh --into . --write`, and re-vendor a vendored copy.

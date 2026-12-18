# ADR-0073 — Sessions follow one operating model in every project

**Status**: accepted
**Date**: 2026-12-13
**Sprint / task**: `S020.T002_SessionRules`
**Amends**: `ADR-0012` clause 2; extends `ADR-0023` to every project that uses `project-workflow`

## Context

A review of one week of the owner's session logs (2026-12-13: 53 sessions, about 1,500 subagents) found the process inside a repository defined and the session itself not. Sessions drifted to unrelated topics in a worktree named for one task (one ran eight days and 369 subagents; 18 were never closed); they started below the repository root and once in `/`; they edited other repositories; they were blocked by a Vault that did not resolve or a plugin not loaded; handover was typed by hand. Checked in this repository the same day: Code-tab sessions still start in `.claude/worktrees/<random>` on `claude/*` although the `WorktreeCreate` hook of `ADR-0023` clause 1b is installed; `worktree.sh` is ai-toolbox's own, so no other project has it; the rule against editing another repository is in no tracked file; `new-artifact.sh` says nothing about a worktree.

`ADR-0012` rejected "one task = one session" as a hard rule, because `SESSION-20260914-0100` closed five S004 tasks, three ADRs and a review in one session. That evidence is about related tasks in one sprint, not drift; the owner's problem is drift.

## Decision

1. **The rules live once**, in `project-workflow`'s `templates/reference/session-rules.md`, copied into each project's `.ai/reference/` and scaffolded by `project-migration` too:
   - A session works on one task at a time, in that task's worktree, named after the task id.
   - A session may close several tasks only when they belong to the same sprint, and it writes each task's handover before starting the next. An unrelated topic is always a new session.
   - A session starts at the repository root.
   - A session edits only its own repository. Work for another repository becomes a task there.
2. **`ADR-0012` clause 2 is amended**, not superseded: resumability stays the mandatory invariant; "one task per session" stops being only advisory and becomes clause 1's second and third rules. Its percentages stay a heuristic.
3. **The tooling ships with the skill.** `worktree.sh`, `handover.sh` and `doctor.sh` are `project-workflow` scripts, run from the installed skill; `scripts/worktree.sh` here becomes a caller of the skill's copy. `new-artifact.sh --kind task` prints the worktree command for the new task.
4. **Handover is a committed file per task**, `<root>/sessions/<task-id>.md`, on a files and a forge tracker alike: the five-line task report and the next step. The agent writes it as its last step (`handover.sh write`); session start prints it (`handover.sh read`). An end hook only flags a missing one: end hooks get 1.5 s (Claude Code) to 3 s (Codex) and no model turn.
5. **`doctor.sh` runs at session start.** It stops the agent (exit 2) only when the session is not at the repository root or the repository is not at its canonical path (`ADR-0074`); every other failed check warns (exit 1), one line each saying what to fix and whether the agent or the owner fixes it. Its Vault check is a reachability test that creates no token; the full `vault_secrets.py check` runs with `doctor.sh --full` and before a session's first push. It reads `.ai-workflow.json`, never a new config file. It never prints a secret value.
6. **One thin adapter per harness** calls the scripts, each recording the harness version it was tested with: Claude Code (`SessionStart`, `SessionEnd` in the plugin), then Codex (`hooks.json`), then OpenCode (a 1.x plugin, start only: 1.18.35 has no end event). `AGENTS.md` carries a fallback line telling an agent to run both scripts by hand where no adapter exists. No harness can block a session from a hook, so "stop" means the agent is told to stop.
7. **Pi is not a client now.** Its events (`session_start`, `session_shutdown`) are noted in `35.AD_HOC_TASKS.md` for a later task. *Amended by ADR-0077.*

## Alternatives considered

- **Supersede `ADR-0012` with "one session = one task".** Rejected by the owner: a session closing a few related tasks was never the problem.
- **A handover file outside git** (gitignored, or a forge comment). Rejected: it does not travel between hosts, and a forge comment makes session start call the forge (`ADR-0037`).
- **`doctor.sh` blocks on every failure.** Rejected: a Vault outage would stop documentation work that needs no secret.
- **Build the four adapters at once.** Rejected: OpenCode's live docs describe a V2 API the installed 1.x does not run, and Pi is not a declared client.

## Consequences

- Every project that adopts the model gets the same start and end, by script and adapter, not by habit.
- Existing projects get it only by a per-project update (`ADR-0075`) and a one-off adoption task each; this repository edits none of them.
- A handover-only change can land through the docs-only fast lane in a strict project only as its own MR, off the default branch, touching `.ai/sessions/` alone (or also an existing brief's Status), with the lane enabled there. On the task's own branch, beside code, it does not qualify.
- "Same sprint" is a weak boundary in a task-by-task bucket such as `S019_PostS18`, whose tasks are unrelated.

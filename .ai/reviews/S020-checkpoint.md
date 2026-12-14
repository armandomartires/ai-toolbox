# S020-checkpoint

**Date**: 2026-12-14
**Sprint completed**: `S020_SessionOperatingModel`

## State of the project

- `tests/validate.sh` passes on every S020 commit. Added to it: `check-doctor`, `check-update-templates` (20 cases), `test-session-hooks` (14), `check-adoption-prompt`; `test-install.sh` holds 112 cases.
- Released: `ai-toolbox-skills` 0.2.0 (project-workflow 13.5.0) and `ai-toolbox-agents` 0.2.1, tagged on both remotes.
- Seen live: the start check in Claude Code 2.1.346 (plugin by `--plugin-dir`) and codex-cli 0.177.4; OpenCode's only in a development trace.
- Not seen live: either end hook or pre-push hook; adoption in any real project.
- Broken but accepted: Code-tab sessions in WSL start in an app-made worktree (`S020.T001`); `doctor.sh` warns about it.

## What changed this sprint

One session model, shipped to every project in project-workflow. See `../30.ROADMAP.md` and the briefs: [T001](../tasks/S020.T001_WorktreeHookTakesEffect.md), [T002](../tasks/S020.T002_SessionRules.md), [T003](../tasks/S020.T003_WorktreeToolingInSkill.md), [T004](../tasks/S020.T004_HandoverFile.md), [T005](../tasks/S020.T005_RepoHome.md), [T006](../tasks/S020.T006_Doctor.md), [T007](../tasks/S020.T007_ClaudeCodeAdapter.md), [T008](../tasks/S020.T008_CodexAdapter.md), [T009](../tasks/S020.T009_OpenCodeAdapter.md), [T010](../tasks/S020.T010_TemplateUpdate.md), [T011](../tasks/S020.T011_Rollout.md), [T012](../tasks/S020.T012_AdoptionPrompt.md).

## The owner's questions, 2026-12-14

1. **The exit 1 in both live sessions** was `WARN worktree: on master, not a task's branch`: both started in the main checkout. That is not about the host. The warning fires at every start in a main checkout, where rule 4 starts a session before `worktree.sh add`, and in every WSL Code-tab session. So it is permanent at start. Recommendation: keep it a warning for an app-made worktree, or a non-task branch with changes; make it a note for a clean main checkout on its trunk, so exit 1 keeps meaning something. Not changed: ad-hoc 083, for your decision.
2. **OpenCode**: not on the installed path. It was seen once, on 1.18.35 (still the installed version), with the plugin loaded from the `S020.T009` worktree's `.opencode/plugins/` and read by a trace plugin; the model call stopped at the provider's login. `install.sh --client opencode` has not run, so `~/.config/opencode/plugins/project-workflow-session.ts` does not exist.
3. **Code-tab worktrees**: no. In WSL the desktop app makes `.claude/worktrees/<slug>` on `claude/<slug>` itself and never calls the `WorktreeCreate` hook (`S020.T001`; this review's session is one). On Windows the hook runs, but it names the worktree after the app's slug: no task id exists when it is made. Not fixable here: the app's worktree creation and naming. What exists: the `doctor.sh` warning, and session-rules' step to make the task's worktree and work in it by path.
4. **Step 4** gives you the commands; the agent never moves anything. For open worktrees, the commands move each one into `<home>-worktrees/` and run `git worktree repair`, and are given only when no other session is open.
5. **Never run on a real project**: the whole playbook. Steps 1, 2 and 4, and the `doctor.sh` part of step 5, ran on scratch clones (`S020.T012`). Never run at all: step 3 (draining: proposals, parking by the session's own handover; only `worktree.sh remove`'s refusal was seen), step 5's fresh-session proof in an adopted project, a real hand merge of a `.new`, `session.gate` with a real gate, `doctor.sh --full` in a project, landing the adoption commit.
6. **Backlog**: ad-hoc 078 (watching merge requests after approval), 079 (generated views) and 080 (Pi) exist. The *Two workflow profiles* reconciliation was not recorded, and the plan is not in this repository: now ad-hoc 082. **Owner steps waiting:**
   - Install the 0.2.0 skills plugin for good: `--plugin-dir` lasts one session (`configs/claude-code/README.md`, *Plugins*).
   - OpenCode: the provider login, `install.sh --client opencode`, one live start.
   - The GitLab releases for both tags (the signing pipeline's manual job), if not yet done.
   - From the runbook's project table: the moves (infrastructure and its four worktrees, ai-command-deck, dashboard-studio), the duplicates to retire (ai-toolbox's on Windows among them), arsha-scraper as a repository, where the workstation-admin project is.
   - Worktrees to clear: `ai-toolbox-worktrees/` (`agent-*`, `S019.T021`, `S019.T027`) and the Code-tab ones in `.claude/worktrees/`.
   - Decisions: `S019.T035`'s namespace; ad-hoc 083.
   - Ad-hoc 057, 058 and 074 (Unexercised), 062, 063.
   - The pilot, llm-lab-console; its findings come back as one task.

## Open risks / known gaps

- The installed skill follows the main checkout, which was at 13.3.1 until it was pulled. The playbook's version floor makes an agent stop.
- The per-task flow discarded the board tool's ticks: T007–T012 were unticked in `GOALS.md` until this commit. Their briefs said `done`, which the tools accept but the schema does not list; both are corrected here.
- The local, untracked `.claude/settings.json` deny rule `Bash(git push * :*)` does not match as meant; the `ask` rule still covers every push.

## Confidence assessment

- Confident of: `doctor.sh`'s stop and warn cases, and the start adapters in Claude Code and Codex (live), the three-way template rule (20 cases, plus a scratch run), the adoption prompt's commands as named (gate-checked).
- Untested in practice: the end and pre-push hooks live; the installed OpenCode plugin; adoption in a real project.
- Wants a second reader: whether "home first" (step 1 stops when away) is the right order for a repository with in-flight worktrees.

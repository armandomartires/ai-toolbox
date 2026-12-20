# Reference: session rules

Read this when you start a session, before you change anything. These rules
are ai-toolbox's ADR-0073; the handover contract they rely on is
`session-handover.md`.

## The rules

1. **One task at a time, in that task's worktree.** The worktree is named
   after the task id (`worktree.sh add S###.T###`, branch `agent/S###.T###`).
   `new-artifact.sh --kind task` prints the command when it writes the brief.
2. **Several tasks only within one sprint.** A session may close more than
   one task only when they belong to the same sprint, and it writes each
   task's handover before it starts the next.
3. **An unrelated topic is a new session.** Do not take it up here: say so,
   and let the person start a session for it.
4. **Start at the repository root.** Not in a subfolder (`.ai/`, `tasks/`,
   `hooks/`), and never in `/` or a home folder.
5. **Edit only this repository.** Work another repository needs becomes a
   task or an issue there, written by a session in that repository. Reading
   another repository is allowed; changing, committing or pushing there is
   not.
6. **Resumability stays the invariant.** Every task can be started cold from
   its brief, `20.PLAN.md` and `30.ROADMAP.md` (`session-handover.md`).

## Where the scripts are

They are `project-workflow`'s, run from the installed skill, never copied into
the project: `~/.claude/skills/project-workflow/scripts/` (Claude Code),
`~/.agents/skills/…` (Codex and Pi), `~/.config/opencode/skills/…` (OpenCode), or
the `ai-toolbox-skills` plugin's `skills/project-workflow/scripts/`. A
project may keep a one-line caller of its own (ai-toolbox's
`scripts/worktree.sh`). `worktree.sh [-C <dir>] add|list|remove` acts on the
repository the current folder is in; its trunk is `origin/HEAD`'s branch.
`handover.sh [-C <dir>] write|read|check` keeps `sessions/<task-id>.md`.
`repo-home.sh path|clone|audit` knows where each repository lives.
`doctor.sh [--full] [--quiet]` checks a session's environment.

A harness's session adapter runs these for the agent, from the installed
skill's `adapters/`: Claude Code's hooks (from `install.sh` or the plugin)
and Codex's `~/.codex/hooks.json` run `doctor.sh` and `handover.sh read` at the start,
`handover.sh check` at the end, and `doctor.sh --full` before the first push;
OpenCode's plugin runs only the start, since OpenCode 1.x has no end event;
Pi's extension (`adapters/pi/`) runs the start on `session_start`, handing the
text to the first prompt, and the end check on quit.
No adapter writes the handover: *Ending* below is always the agent's own
step, with an adapter or without one.

## Where a repository lives

One home per repository: `~/work/<its full GitLab path>`, the path from
`origin`'s URL (`repo-home.sh path`); a Windows-only project uses the same
path under `C:\Users\<user>\work`. Clone with `repo-home.sh clone
<group/.../name>`. A second clone on the other system is a duplicate to
retire, not to move. A checkout that is not at its home yet records why in
`.ai-workflow.json`'s `session.home_exception`. `repo-home.sh audit <root>...`
lists what is away, duplicated or a stray worktree, and moves nothing.

## Starting

1. Run `doctor.sh`. Exit 2 means stop and tell the owner why (not at the
   repository root, or the repository away from its home); exit 1, report
   each warning and go on. A `note` line is what to do next: in the main
   checkout or a harness's worktree, make or resume the task's worktree,
   `worktree.sh add S###.T###`, and work in that path.
2. Read `AGENTS.md`, this convention's entry point, `20.PLAN.md`, then the
   brief, `Inputs` first, and the task's last handover: `handover.sh read`.

**A worktree the harness made for you is not the task's.** Some harnesses
create a worktree per session under their own name (Claude Code's desktop app
in WSL: `.claude/worktrees/<slug>` on `claude/<slug>`); the session starts
there, which is expected. Make the task's worktree with `worktree.sh add
S###.T###` and work in it by its path. Never edit, commit in or land the
harness's worktree. Archiving the session does not remove it: once the
session is archived, `worktree.sh remove <slug>` does, and refuses while it
holds work that would be lost.

The task's branch is `agent/S###.T###`, or `agent/<tool>/S###.T###` where
`.ai-workflow.json` sets `session.branch_tool` (a merge service that expects
`agent/<tool>/<slug>`); the task id is always the last segment.

Before a session's first push, run `doctor.sh --full`: it adds the full
Vault check, which logs in; the start check sends no token.

## Ending

1. Finish with the task report (`git-workflow.md`), and record the handover
   in the brief's `Outputs / handover` and `Next:`. Then write it to the
   task's handover, `sessions/<task-id>.md`, and commit it with the task's
   last commit: `handover.sh write --task S###.T### < report`.
   `handover.sh read` prints it at the next start; `handover.sh check` says
   whether it is missing or stale. Before that commit, where agent-watch is
   loaded (its `cost` tool exists), record the session's cost on the brief:
   pipe the tool's answer into `brief_cost.py record <brief>`, which keeps one
   record per session and writes the sum (ADR-0070, ADR-0078 in ai-toolbox).
   Without the tool, write nothing: an unknown cost is no line, never $0.
2. A finished task ends the session unless the next task is in the same
   sprint (rule 2). A new topic is a new session (rule 3).
3. To park an unfinished task in a project whose merges need approval, land
   its handover (and, if it changed, the brief's Status line) as a merge
   request of its own, off the default branch: it qualifies for the docs-only
   fast lane where that is on (`agent-mr-flow.md`), and beside code it does
   not.
4. Where the default branch takes merge requests only, the task's own merge
   request sets its brief to `completed`: merging it completes the task, and a
   rejected one never lands. A second merge request only closes a task merged
   without that line (`task-lifecycle.md`).

# ADR-0072 — Published mods load from the organization library; a checkout copy only where a mod is developed

**Status**: accepted
**Date**: 2026-12-12
**Sprint / task**: `S019_PostS18 / S019.T033_ModsLoadFromLibrary`
**Supersedes**: `ADR-0051` clause 3 for everyday sessions, and clause 5's "publishing is the human's stage"; amends `ADR-0054` clause 6 (`install.sh` lists no mod).

## Context

Since `TASK-0222`, `scripts/install.sh --client claude-code` writes every mod folder of the main checkout into `CLAUDE_CODE_PLUGIN_DIRS` in `~/.claude/settings.json`. A plugin named there replaces a same-named installed one. Every session on the host therefore ran whatever the main checkout held: a change pushed to `master` reached no session until the checkout was pulled, and an uncommitted edit there reached all of them. On 2026-12-05 (`S019.T009`) the four library copies were uninstalled on claude.ai, along with a CLI update, to stop desktop sessions needing a forced reload. Which of the two fixed it is not known.

On 2026-12-12 the human asked that mods load from the organization library once they are pushed to `master`, not from local folders. The library already holds all four mods: agent-watch 0.15.0, task-compass 0.15.0, switchboard 0.10.0 and task-orchestrator 0.9.0, all updated that day.

## Decision

1. **An everyday session loads a mod from the organization library** (`<name>@claudeai-organization-library`, installed on claude.ai). `install.sh` no longer writes the checkout's mods into `CLAUDE_CODE_PLUGIN_DIRS`. On its next run it removes the entries it wrote before, which are paths to this checkout's `mods/<name>/claude`, and leaves every other entry as it is. It drops `CLAUDE_CODE_PLUGIN_DIR_WATCH` only when no entry is left.
   **Except on WSL** (added 2026-12-13): the organization library does not reach a session there. A native Windows session loaded task-compass 0.15.2 from the library, while the WSL host's synced copies stayed at 0.12.5 through a full reload. On a WSL host `install.sh` therefore lists the **main** checkout's selected mods, as before this ADR, keeps the watch flag on, and removes any other entry of a checkout's mod (a worktree's, an unselected one's). A WSL session runs the checked-out `master`, not what was published; `INSTALL_SH_WSL=1|0` overrides the detection.
2. **A session that develops a mod loads the checkout's copy for itself:** `scripts/dev-mods.py <name>` copies it into that session's dev-mods folder (`ADR-0051` clause 3, *copy, never link*). The pane's version line still says which copy draws. Where the library's copy draws over it, as on 2026-11-03, the library copy is turned off on claude.ai for the length of the live check.
3. **Publishing follows the push.** Once a mod's commit is confirmed on `origin`, the agent calls `PublishPlugin` for each mod whose `version` changed. The tool shows the person every file and sends nothing without their yes, and that yes is the authorization. A mod's task is done only when its new version is in the library, or when the person declines and the report says so. A mod the organization installs for its members (Required) is refused by the tool; the person publishes the upload from claude.ai (seen 2026-12-13, `S019.T034`).
4. **The live check of a mod change is made on the library copy** wherever it can be: publish, then reload. A check that has to come before publishing uses the dev-mods copy of clause 2.

## Alternatives considered

- **A marketplace in the GitLab repository** (`.claude-plugin/marketplace.json`, installed with `claude plugin marketplace add`). Rejected by the human: it needs every host's CLI to authenticate to the intranet GitLab, and the desktop app's handling of such a marketplace is unexercised.
- **Keep `CLAUDE_CODE_PLUGIN_DIRS` and pull the main checkout after each push.** Rejected: an uncommitted edit in that checkout still reaches every session, and the pull is a step that is easy to forget.

## Consequences

- A session runs exactly what was published: nothing unpushed reaches it, and teammates and this host run the same copy. A WSL session is the exception (clause 1): it runs the main checkout, so pull it after a push for WSL to see the change.
- A mod change has one more step after the push, the publish, and the person approves it in the tool's own dialog.
- The forced-reload trouble of `S019.T009` may come back once library copies are installed again. If it does, check the CLI version first, then read the mod's version line.
- An organization that reviews submissions delays the new version until an administrator approves it; the task report says when a version is waiting.

# ADR-0074 — One home per repository, derived from its GitLab path

**Status**: accepted
**Date**: 2026-12-13
**Sprint / task**: `S020.T005_RepoHome`

## Context

Checked on 2026-12-13: repositories live under two roots, `~/work` and `~/ai-work`, on both WSL and Windows. ai-toolbox and infrastructure are cloned on both systems, ai-command-deck on both; infrastructure has four worktrees beside it under free names (`-estate`, `-noredirect`, `-s135`, `-s135t001`). GitLab paths nest (`sigmarecon/sysadmin/infrastructure`, `sigmarecon/customers/agency/dgx-spark`), and local folder names differ from them (`sigma-infrastructure`, `ax206-dashboard` for `sigmarecon/products/dashboard-studio`). ai-toolbox sits in a personal namespace (`armando.martires/ai-toolbox`). `doctor.sh` (`ADR-0073` clause 5) needs a rule it can check.

## Decision

1. **A repository's home is `~/work/<full GitLab path>` in WSL**, the path taken from the `origin` URL with the host and `.git` removed. A Windows-only project follows the same rule under `C:\Users\<user>\work\<full GitLab path>`.
2. **A repository has one home.** A second clone of it on the other system is a duplicate for the owner to retire, not a checkout to relocate.
3. **Worktrees sit beside the home**, in `<home>-worktrees/<task-id>`, as `worktree.sh` makes them (`ADR-0023`).
4. **`repo-home.sh`** (a `project-workflow` script) owns the derivation: `path` prints a repository's home, `clone <gitlab-path>` clones into it, and `audit <root>...` lists, read-only, every checkout away from its home and every duplicate. `doctor.sh` calls `path`; the rule is written once, there and in `session-rules.md`.
5. **ai-toolbox keeps its path for now.** It moves once, together with any move out of the personal namespace, as one later task (`S019.T035`); `doctor.sh` treats it as a recorded exception until then.
6. **Nothing is moved or deleted by the tooling.** Moving a checkout is the owner's step.

## Alternatives considered

- **`~/work/sigmarecon/<group>/<repo>`.** Rejected: GitLab groups nest, and the personal namespace does not fit under `sigmarecon/`.
- **Keep the local folder names.** Rejected: nothing derives them, so nothing can check them.
- **Relocate the Windows duplicates.** Rejected by the owner: one home means retiring them.

## Consequences

- A session can be checked for the right place without asking anyone.
- Until the owner moves them, the checkouts away from home fail the path check (infrastructure and its worktrees, everything under `~/ai-work`, the Windows projects), and a session there is stopped by `doctor.sh` once the project adopts the model: the audit list is the owner's moving list, and each project's adoption waits for its move.
- The intranet host name never enters a tracked file: the rule uses only the URL's path.

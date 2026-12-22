# Operations Runbook

## Environments
- Development: Windows 11 + WSL; local repo; quick/unit tests.
- Deployment targets (no staging/production web tier for this repo):
  local agent clients (`~/.claude/skills`, OpenCode, Pi, LM Studio config)
  and lab machines, via `scripts/install.sh`.

## Environment variables
`.env.example` is the committed template. **Secret values live in Vault**
(ADR-0030). `secrets.map` names which variable comes from which secret, and
`skills/vault-secrets/scripts/vault_secrets.py exec <VAR> -- <command>` puts
them into that one command's environment, never into a shell. Everything
else, which is configuration and not secret, is exported from your shell
profile or a `.env` you source; nothing in the repo loads `.env`
automatically. An exported value always wins over Vault.

| Variable | Needed for | Required? | Comes from |
|----------|-----------|-----------|------------|
| `GITLAB_URL` | base URL of the intranet GitLab that hosts `origin` (ADR-0028) | only to fetch/push `origin` | shell profile |
| `GITLAB_PUSH_TOKEN` | fetching/pushing `origin` — a project access token, `read_repository` + `write_repository`, this project only | only to fetch/push `origin` | Vault, via the per-host map |
| `GITLAB_TOKEN` | the human's own admin token; used only for API administration (creating the project and its push token). **Never sent by git**, and in no map: the `gitlab` backend prompts for it | no | the human, at a prompt |
| `GITHUB_URL` | the account that owns the `github` mirror | no: GitLab pushes the mirror (TASK-0170) | shell profile |
| `VAULT_ADDR` | `https://` address of the intranet Vault; internal, so never in a tracked file | to use any secret | shell profile |
| `VAULT_CACERT` | the internal root CA certificate that verifies Vault | unless the system trusts that CA | shell profile |
| `WORKSPACE_ROOT` | the ansible MCP server (`mcp-servers/ansible/server.json`) | to run that server | wiring |

Rules that are enforced, not merely advised:

- **`.env.example` carries names and meanings, never values.** Same rule as
  a manifest's `environment` block (ADR-0009).
- **`tests/validate.sh` asserts every `required` variable in any
  `server.json` appears in `.env.example`**, so a new server cannot add a
  requirement nobody can discover. It checks *documentation*, not whether a
  variable is set — a presence check would fail on every fresh clone and in
  CI, and a gate that cannot pass on a clean checkout stops being run.
- **Nothing here is needed to validate or develop locally.** `validate.sh`
  passes with the whole file empty.
- **Never put a token in a remote URL.** `git remote -v` must stay
  token-free; authenticate the push instead.
- **`secrets.map` holds names and paths only, and each of its variables
  appears in `.env.example`.** `tests/test-vault-secrets.sh`, run by the gate,
  checks both.

## Secrets on a new host

For a repository declaring `vault_role`, use the session model (`ADR-0057`):

1. The owner completes the daily LDAP/TOTP identity and registered project
   roles, including explicit `update` on `auth/token/revoke-self` in the app
   policy. Do not apply those Vault changes from this repository.
2. Provide the native keychain: Windows Credential Manager, macOS Keychain,
   or an unlocked Secret Service session with `secret-tool`. A missing or
   locked backend is a stop, never permission to create a plaintext cache.
3. Configure `VAULT_ADDR`, `VAULT_CACERT` and the private
   `VAULT_PROJECTS_MOUNT` outside tracked files. `VAULT_LDAP_MOUNT` defaults
   to `ldap`; project identity comes only from `secrets.conf`.
4. The human runs `vault_secrets.py login` (LDAP, then TOTP), followed by
   `check`. No `~/.vault-token` or AppRole secret_id is written. The loader
   refuses any admin/root token and retains only developer plus default.
5. `exec VAR -- CMD` issues a project token and revokes it before command
   start. A failed revocation stops. Agents use the future isolated launcher
   through `issue --agent NAME --token-fd FD` (Windows also supports a pipe
   `--token-handle`); the token is never printed or passed in argv.

**ai-toolbox is not aligned by TASK-0259.** Its existing `secrets.conf`,
per-host AppRole and private map still authenticate its own push. Do not
remove or replace them here. That migration and the alignment CI job belong
to sigma-infrastructure S096.T007 after T005 and T009. The legacy host
procedure below remains applicable until then.


Once per host, and the host then needs no exported token at all (ADR-0030):

1. **Trust the internal root CA.** Copy its *public* certificate to a stable
   place, for example `~/.config/vault/root-ca.crt`. The domain's CA publishes
   it. Then confirm it verifies Vault: `curl --cacert <file>
   "$VAULT_ADDR/v1/sys/health"` must succeed without `-k`. It is public, but
   it names internal hosts, so it never goes in this repository.
2. **Export the two non-secret variables** from the shell profile:
   `VAULT_ADDR=https://<vault-host>:8200` and
   `VAULT_CACERT=~/.config/vault/root-ca.crt`.
3. **Log in**, from the repo root:
   `python3 skills/vault-secrets/scripts/vault_secrets.py login`. It asks
   for your AD password. Only a child token limited to `workstation-read` is
   stored, in `~/.vault-token` at mode 600, and it lasts 8 hours. Log in again
   when it expires; `exec` exits 3 and says so.
4. **Place the per-host map** at `~/.config/vault/ai-toolbox.map`, mode 600,
   copied from another workstation (`scp`, never via `/mnt/c` or a synced
   folder), and export
   `VAULT_SECRETS_MAPS=secrets.map:$HOME/.config/vault/ai-toolbox.map`. It
   maps `GITLAB_PUSH_TOKEN`. The tracked `secrets.map` maps nothing, because
   the path names a mount whose name is private (TASK-0169).
5. **Check:** `python3 skills/vault-secrets/scripts/vault_secrets.py check`.
   Every variable in both maps must read `readable from …`. One that
   reads `shadows Vault` is still exported somewhere, typically the shell
   profile: remove that export.
6. **List the private host names** the gate must keep out of tracked files
   in `.git/info/private-patterns`: one fixed string per line,
   case-insensitive, `#` for comments. A prefix covers a family (one line for
   every PVE node). git never tracks the file, so each clone needs it; every
   worktree of a clone shares it. The `origin` host needs no line, because
   `scripts/check-private-names.sh` derives it (TASK-0162).

**Writing or rotating a secret** is a human step. Run
`python3 skills/vault-secrets/scripts/vault_secrets.py put <VAR>`, then paste
the value at the hidden prompt, or pipe it in from somewhere that keeps it
out of shell history. It asks for your AD password again, because writes
never use the stored read-only token. No host needs changing afterwards.
What the Vault side must provide is in
`skills/vault-secrets/references/vault-layout.md`.

### Intranet TLS on a Windows host

Measured 2026-10-10 on one domain-joined Windows 11 host (`TASK-0148`). Every
intranet endpoint checked chains to a single internal root CA: `origin` on
HTTPS, and the domain controller on HTTPS and LDAPS. **The domain had already
installed that root in `Cert:\LocalMachine\Root`, so nothing needed
installing.** The failures came from two clients that either ignore that
store or reject what is in it:

- **Git for Windows** ships `http.sslBackend=openssl` in its system
  gitconfig, so it checks certificates against its own bundle. The error is
  `self-signed certificate in certificate chain (19)`. Fix it once per user:

  ```bash
  git config --global http.sslBackend schannel
  ```

  Git then uses the Windows store, for both `origin` and the `github` mirror.
- **curl**, both `curl.exe` and Git Bash's (both Schannel builds), fails with
  `CRYPT_E_NO_REVOCATION_CHECK`. The internal certificates carry no CRL
  Distribution Point, so a strict revocation check cannot complete. Fix it by
  adding the line `ssl-revoke-best-effort` to `~/.curlrc`. curl still checks
  revocation whenever a certificate names a CRL. **The lasting fix is
  server-side**: certificates issued with a CRL Distribution Point. Then the
  line can go.

Already fine, with nothing to do: Python's standard library, which loads the
Windows store; Node 24; and the WSL distributions. Each distribution had the
root in its own anchor directory: `/usr/local/share/ca-certificates/` on
Ubuntu, `/etc/pki/ca-trust/source/anchors/` on AlmaLinux. **Not checked:**
Vault, since `VAULT_ADDR` was unset on that host. Step 1's `curl --cacert`
check above still applies.

Check: `git ls-remote origin master` prints a hash, and
`curl -sSL -o /dev/null -w '%{http_code}\n' "$GITLAB_URL"` prints `200`.
Keep the `-L`: GitLab redirects, from an `http://` `$GITLAB_URL` to `https://`
and from the root to the sign-in page, and without `-L` curl stops at the
redirect, which for `http://` means TLS is never tested.

## An application identity for this codebase (AppRole)

This codebase also has its own Vault identity (ADR-0031). It can read,
create and edit secrets under its own prefix, never delete them, and asks
for no password. Turn it on for a shell with:

```bash
export VAULT_AUTH_METHOD=approle
export VAULT_APPROLE_FILE=~/.config/vault/ai-toolbox.approle
export VAULT_SECRETS_MAPS=secrets.map:$HOME/.config/vault/ai-toolbox.map
```

- **Two files, both mode 600 and outside the repo:**
  - the credential (`role_id` and `secret_id`), which the loader refuses if
    anyone else can read it;
  - the private map, which names the secrets moved out of the old local
    `.env` and stays off the public mirror.
- **Each command logs in for itself and keeps no token.**
  `vault_secrets.py check` should list every variable from both maps as
  readable.
- **A new host gets its own `secret_id`,** issued with admin rights per
  `vault-layout.md`. Do not copy another host's: then a lost laptop can be
  cut off alone. Copy the private map securely (`scp`, mode 600), never via
  `/mnt/c` or a synced folder.
- **On Windows** (`TASK-0227`), set the three variables as user environment
  variables, and keep `~` in both map paths, since the map list is split on
  `:`. Save the credential under `%USERPROFILE%\.config\vault\`: a file there
  inherits access for you, SYSTEM and Administrators only, which is what the
  loader accepts. Python reports every Windows file as mode 666, so the loader
  reads the access list there instead; when it refuses, it prints the
  `icacls` command that fixes the file.
- **Revoke or rotate:** destroy the host's `secret_id` by its accessor, which
  is printed at issue and kept in the file, then issue a new one. The
  `secret_id` expires after one year; `exec` then exits 3 with `AppRole
  login failed`.
- **Writes happen only on the human's instruction**, including an agent's
  `put`. Every overwrite stays recoverable: KV keeps the earlier versions.

## New project secrets

A project scaffolded by `project-workflow` chooses where its secrets live
(ADR-0034). Run these from that project's root, with this repo's
`skills/vault-secrets/scripts/vault_secrets.py` (installed by
`scripts/install.sh`):

1. **Declare:** `vault_secrets.py init --backend local|vault|gitlab|github --project <name>`.
   - Add `--gitlab-project group/name` or `--github-repo owner/name` for those backends.
   - Commit `secrets.conf`, `.gitignore`, `.env.example` and, for `vault`, `secrets.map`.
2. **Vault only: provision (a Vault admin). Experimental:** never run against a real Vault (`S019.T072`, ADR-0039); a new project prefers `init --role` (ADR-0057).
   - Run `vault_secrets.py provision --dry-run` first, to see what will be created.
   - Then run `provision` itself, with the admin's LDAP login or `VAULT_TOKEN` holding `secrets-provisioner` (`vault-layout.md`, *A project's own mount*).
   - A second run must print only `unchanged:` lines.
3. **Vault only: grant readers.**
   - Ask the estate to map `<name>-read`, and `<name>-write` for writers, in its LDAP configuration.
   - Then each user runs `vault_secrets.py login` again.
4. **Vault only: give a host the AppRole, if it needs one.**
   - Issue a `secret_id` for that host with admin rights: `POST auth/approle/role/<name>/secret-id`.
   - Read the `role_id` from `auth/approle/role/<name>/role-id`.
   - Store both as `~/.config/vault/<name>.approle`, mode 600, exactly as for ai-toolbox above.
5. **Write the values:** name each variable in `.env.example` (and, for `vault`, map it in `secrets.map`), then run `vault_secrets.py put VAR`.
   - **`github`:** `gh` must be installed and logged in, or `GH_TOKEN` exported, with access to the repository's secrets.
   - **`gitlab`:** export `GITLAB_URL` and a `GITLAB_TOKEN` with `api` scope and Maintainer on that project, or let `put` prompt for it.
     - Prefer a project access token for that project alone over a personal one.
     - The intranet instance serves `https://` (`TASK-0166`), so set `GITLAB_URL` to `https://` and `put` needs no flag. An `http://` value needs `--allow-http`, and then the token crosses the network in cleartext (ADR-0028).
6. **Check:** `vault_secrets.py check`.

**Migrating an existing repository** (`project-migration`, Phase 3b) adds one step between 5 and 6:
- `vault_secrets.py import --from <old env file> --dry-run` shows which names would move.
- `import --from <old env file>` moves the values without anyone retyping them.
- The old file stays until you delete it, and a secret that was ever committed must be rotated.

## Procedures
- Run locally: clone on WSL; `bash scripts/install.sh link` (deploys
  skills to every installed client; clients whose config dir is absent are
  skipped, not created).
- Deploy to one client: `bash scripts/install.sh link --client opencode`
  (or `claude-code`). `copy` instead of `link` for checkouts without
  symlink support.
- Check what is installed: `bash scripts/install.sh --status`. One line per
  client and skill: `linked` to this checkout, or `COPY` with its version
  against the repo's, and `STALE` when they differ. A report, not a gate.
- Validate: `bash tests/validate.sh`.
- Regenerate index after component changes: `bash scripts/sync-registry.sh`.
- Smoke-test MCP servers: `bash tests/smoke-mcp.sh` (all) or
  `--server <name>` (one); `--timeout <seconds>` to adjust the per-server
  bound (default 90).
- Add an MCP server to a client: see configs/<client>/README.md.
- Roll back: `git revert` the component's commit, re-run install.sh.

## Pre-commit gate
`scripts/install.sh` activates the tracked hook with
`git config core.hooksPath .githooks`. From then on `tests/validate.sh`
runs before every commit and blocks a failing one.

- Bypass: `git commit --no-verify` — legitimate for work-in-progress, a
  scratch branch, or fixing the gate itself. Not for dodging a real
  failure.
- Hooks are tracked in `.githooks/`, not `.git/hooks/`, so they are
  version-controlled and survive a fresh clone. `.git/` is not.
- The hook runs **only** `validate.sh` — offline, and sub-second *on a
  native filesystem* (~570 ms). On a `/mnt/c` WSL checkout expect ~1000 ms:
  the Windows filesystem bridge, not the checks. `validate.sh`'s own cost
  comment owns these numbers and explains why you should measure on a
  native path before concluding a check is expensive.
  `tests/smoke-mcp.sh` must never be added: it fetches upstream packages
  and would make every commit slow and offline-hostile.
- **Removing the hook takes two steps.** `git revert` of the commit that
  added it does not deactivate it, because `core.hooksPath` lives in
  `.git/config`, which is not version-controlled. Also run
  `git config --unset core.hooksPath`.
### The `core.filemode=false` trap

On a WSL `/mnt/c` checkout `core.filemode` is `false`, and the 9p mount
reports every file `rwxrwxrwx` while silently ignoring `chmod -x`. The
consequence is worth stating precisely, because the obvious fix does not
work and the symptom does not appear where the cause is:

- `chmod +x` **never reaches git's index** here. It appears to succeed.
- The hook still runs fine *locally* — git invokes it through the OS and
  the mount claims it is executable. Nothing looks wrong.
- If git recorded the mode as `100644`, the hook is **silently ignored on
  any machine that honours the executable bit**. The gate does not error;
  it simply never fires.

So the bit that matters is the one git *records*, not the one the
filesystem reports:

```
git update-index --chmod=+x .githooks/pre-commit   # the fix that works
git ls-files -s .githooks/pre-commit               # verify: expect 100755
```

Two places check this, deliberately:

| | When | Behaviour |
|---|---|---|
| `scripts/install.sh` | first script a fresh clone runs | **warns**, names the fix, and adds the `chmod`-won't-work note when `core.filemode=false`. Advisory: never exits non-zero, never mutates the index. |
| `tests/validate.sh` | every commit, via the hook | **fails**. Authoritative. |

`validate.sh` checks the recorded mode rather than `[ -x ]` for the same
reason: on this mount `[ -x ]` can never fail, making it a check incapable
of detecting its own failure case.

### Line endings on a Windows host

**Run this repo's scripts with Git Bash, not the `bash` PowerShell finds.**
On this host `C:\Windows\system32\bash.exe` (WSL, a Linux bash) sits ahead
of Git's on `PATH`, so `bash scripts/install.sh` from PowerShell ran under
WSL and failed at `set: pipefail\r: invalid option name` (2026-11-08,
`TASK-0262`). From PowerShell, call Git's bash by path:

```powershell
& 'C:\Program Files\Git\bin\bash.exe' scripts/install.sh --client claude-code
```

The `
` came from `core.autocrlf=true`, Git for Windows' installer
default: with no `.gitattributes`, it checked out 88 of the 91 tracked
scripts CRLF. Git Bash tolerates the carriage return, which is why the
pre-commit gate passed on every run here and never saw it. `.gitattributes`
now forces LF for `*.sh`, `*.py`, `.githooks/*` and
`configs/claude-code/hooks/*`; the index already held LF for all of them,
so no blob changed. A clone checked out before that keeps its CRLF copies
until they are rewritten. `git checkout-index -f -a` does not do it: a file whose
content matches the index is left alone, so delete the clean copies and check
them out again (verified 2026-11-08):

```bash
git ls-files --eol -- '*.sh' '*.py' | awk '$2=="w/crlf"{print $NF}' | xargs rm -f
git checkout -- .                  # the copies were clean; git rewrites them under the attributes
git ls-files --eol -- '*.sh' '*.py' | awk '{print $2}' | sort | uniq -c   # expect w/lf only
```

The 13 blobs that do hold CRLF (the templates
`sync-templates.sh` renders) are left as they are; a `* text=auto` rule
would rewrite them and is a decision of its own.

## One worktree per agent session

**Two agent sessions must never share this checkout.** A git index is a
single mutable resource with no locking between sessions, so the failure mode
is not a merge conflict — it is **one session committing another's
half-finished work**, which no gate here can detect. It has happened: see
`ADR-0023` for the two occurrences and the decision.

The main checkout stays on `master` and is the **integration tree**. Each
session works in its own worktree on its own branch.

```bash
scripts/worktree.sh add S017.T007   # create, or resume, the task's worktree
scripts/worktree.sh list            # every worktree; main checkout, nested
                                    # and foreign-prefix entries marked
scripts/worktree.sh remove S017.T007  # by name or path; refuses lost work
```

Worktrees are created as **siblings** of the repo, in
`../ai-toolbox-worktrees/<name>`, on branch `agent/<name>`. **The name is the
task id** (`S###.T###`, ADR-0023 clause 1a, ADR-0066): a later session that continues
the task runs the same `add` and resumes the branch, which the brief records
as `Branch:` in its Status block and the Compass board as an indented
`branch:` line. Not the sprint: a sprint branch is shared and long-lived. A
free name is for probes and the Claude Code hook below, and is landed or
removed the same day. Never put a worktree inside the repo: `tests/validate.sh`
and `scripts/sync-registry.sh` glob component directories and `git status`
would see the nested tree. On this Windows host the gate `add` runs to prove
itself took about eight minutes (2026-11-08); it is the same gate the commit
runs.

### Landing work

Git refuses to check out the same branch in two worktrees, so a session
cannot commit on `master` directly. It lands instead:

```bash
git fetch origin
git rebase origin/master          # replay this session's commits on top
git push origin HEAD:master       # land them; master stays linear
```

`origin` is private, so the fetch and the push each need the credential
from *Authenticating a push* below (`vgit_origin …`); the
commands are written bare here for readability. The `github` mirror follows
by itself through GitLab's push mirror and is never pushed directly (see
*Authenticating a push*).

**This preserves `AGENTS.md`'s "one task = one commit" rule.** `master` still
receives one commit per task, still linear, still gated — the only added step
is the rebase. A rejected push means `master` moved; rebase again. There is no
PR or review step, deliberately (`ADR-0007` keeps this repo trunk-based).

**Landing an unattended run's branch** needs no extra step. Each task file
the run's `closer` closed carries two fixed lines, which the OpenCode driver
checks were written verbatim (`TASK-0099`):

```
- Commit: in git — the subject carries the task id (run <run-id>)
- Push: not taken — the run pushes nothing
```

Git is the record (`ADR-0033`): `git log --grep <task id>` on `master` finds
the landed commit, so no follow-up commit edits them.

Then remove the worktree. These are for isolation, not for parallel
development, so they should be short-lived:

```bash
scripts/worktree.sh remove S017.T007
```

`remove` refuses while the worktree has uncommitted changes or commits not
yet on `origin/master`, and says which. It also takes a path, and reads the
branch from the worktree itself, so a `claude/…`, `worktree-agent-…` or
detached worktree is removed the same way.

### Claude Code's own worktrees

The desktop app's Code-tab sessions and the Agent tool's `isolation:
"worktree"` subagents make worktrees of their own, by default at
`.claude/worktrees/<name>` **inside the repo**, on `claude/<slug>` and
`worktree-agent-<id>`. They are sessions under ADR-0023 (clause 1b) and
follow the sibling rule through a hook:

1. `bash scripts/install.sh --client claude-code` emits a
   `WorktreeCreate`/`WorktreeRemove` hook pair into the project's
   `.claude/settings.json` (source: `configs/claude-code/hooks/`, tracked;
   `.claude/` is not). The create hook runs `worktree.sh add <slug> --from
   <HEAD of the input's cwd>` (when that `cwd` is a checkout of this
   repository; otherwise the main checkout's HEAD) and answers the sibling
   path, so an isolated subagent starts at its session's commits (committed
   ones only: uncommitted changes in the caller are not carried over); the remove hook runs `worktree.sh remove
   <path>` and keeps the worktree when that refuses.
2. The desktop fires `WorktreeCreate` for a Code-tab worktree session
   (measured 2026-11-09), with `$CLAUDE_PROJECT_DIR` **empty** and through
   `cmd.exe` on Windows, which is why `install.sh` writes the absolute
   path and, on a Windows host, a cmd line that calls Git's `bin\bash.exe`
   by its full path (`configs/claude-code/README.md`, *Worktrees*). The
   desktop's *Worktree location* and *Branch prefix* settings are
   account-wide, so this repo asks for no value there.
3. **Not in WSL** (`S020.T001`, 2026-12-13). When the session's Claude Code
   runs in WSL, the desktop app makes the session's worktree itself, always
   at `.claude/worktrees/<slug>` on `claude/<slug>` (the *Branch prefix*
   setting), and never asks the hook; its *Worktree location* setting is not
   read for WSL. Isolated subagents still go through the hook. Make the
   task's worktree with `worktree.sh add S###.T###` and work in it by its
   path (`cd <path> && …` per command, since the session's shell returns to
   its own folder); land or remove the app's `claude/<slug>` branch the same
   day.

A hook-made branch is `agent/<slug>`, since the hook has no task id. Once the
task is known, prefer `worktree.sh add S###.T###` and land or remove the slug
branch the same day. `worktree.sh list` marks what is nested or on a foreign
prefix; a `worktree-agent-*` branch holding commits is landed like any
session branch.

### The gate runs in a worktree — verify it, don't assume it

`core.hooksPath` is `.githooks`, shared across worktrees and resolved inside
each, so `.githooks/pre-commit` runs there and **refuses a bad commit**
exactly as it does here. `worktree.sh add` reports the gate's state for the
new worktree and says so when it is not runnable as a bare path.

> **Why `worktree.sh` tests the gate by running it rather than with `-x`:**
> on `/mnt/c` (DrvFs) every file reports mode `0777` regardless of what git
> records, so `-x` cannot tell the truth here. `core.filemode` is `false` for
> the same reason. Until 2026-09-23 every script in this repo was recorded
> `100644`, which nothing noticed because the hook and CI both invoke
> `bash tests/validate.sh` — but a worktree on a real Linux filesystem got
> `Permission denied`, exit 126. Fixed by `TASK-0070` with
> `git update-index --chmod=+x`; a plain `chmod` is invisible while
> `core.filemode` is `false`.

### A worktree on the Linux filesystem is roughly twice as fast

The gate costs about 570 ms on a native filesystem and about 1000 ms on a
`/mnt/c` checkout — the Windows filesystem bridge, not the checks
(`tests/validate.sh:306-314` owns those numbers). Placing a worktree under
`~/` instead of `/mnt/c` halves that, at the cost of the tree not being
visible to Windows tools. Both work; pick per session.

## Skill deployment targets
| Client | Skills target | Deployed by install.sh |
|--------|---------------|------------------------|
| Claude Code | `~/.claude/skills/` | yes |
| OpenCode | `~/.config/opencode/skills/` | yes |
| Codex | `~/.agents/skills/` (stripped copies) | yes, when `~/.codex` exists |
| Pi | `~/.agents/skills/`, the Codex row's folder, so a name is never seen twice; skills and the session adapter only (`ADR-0077`) | yes, when `~/.pi/agent` exists |
| Bionic (LM Studio) | `~/.lmstudio/skills/` global · `<project>/.agents/skills/` project | no — global installs are approval-gated (ADR-0020) |

**Link, so every project stays current.** A linked skill is this checkout's
directory, so every project on the machine reads whatever `master` the
checkout has: `git pull` is the update, and nothing is re-installed. On
Windows (Git Bash) `link` makes a directory junction, since Git Bash's
`ln -s` silently copies; a junction needs neither admin rights nor Developer
Mode (TASK-0160). Each link is verified after it is made. Keep the main
checkout on `master`: a branch checked out there is what every project sees.
Agents are emitted copies (ADR-0018), so re-run `install.sh` after an agent
changes.

`install.sh` replaces a client-side skill only when this repo owns a skill
of that name, and announces replacing any pre-existing real directory.
Skills the repo does not own (e.g. `agent-tiers` under OpenCode) are never
touched. Every client in `install.sh`'s list must have a
`configs/<client>/README.md`; `tests/validate.sh` enforces the pairing.

## Loading a mod in development
Mods load from the organization library (`ADR-0072`): an everyday session
runs `<name>@claudeai-organization-library`, installed on claude.ai, so it
runs exactly what was published. `scripts/install.sh` no longer writes the
checkout's mods into `CLAUDE_CODE_PLUGIN_DIRS`, an `env` entry of that host's
`~/.claude/settings.json` (on Windows, `%USERPROFILE%\.claude\settings.json`,
the one the desktop app reads). It removes the entries it wrote before, the
paths to this checkout's `mods/<name>/claude` in either form, keeps every
other entry and `CLAUDE_CODE_PLUGIN_DIR_WATCH` while one is left, and removes
both keys when none is. From a linked worktree it matches the main
checkout's folders too, the paths the settings name. Only mods currently
under `mods/` are matched: the entry of a deleted or renamed mod is left, to
remove by hand. **On WSL it lists the mods instead:** the organization library
does not reach a WSL session (`S019.T033`), so there `install.sh` lists the
main checkout's selected mods and keeps the watch flag on, as before
`ADR-0072`; pull the main checkout after a push for WSL sessions to see the
change. Detection reads `/proc/version` and `WSL_DISTRO_NAME`;
`INSTALL_SH_WSL=1` or `0` overrides it. Run it once per host, from that
host's checkout:

```bash
scripts/install.sh --client claude-code
scripts/install.sh --status    # a leftover mod path is listed as one to REMOVE; on WSL an unlisted mod is MISSING
```

Windows, WSL and each SSH machine read their own settings file, so each needs
its own run. A session that develops a mod loads the checkout's copy for
itself with `python3 scripts/dev-mods.py <mod> [--watch]` (below). The version
line each pane prints says which copy draws.

- **Edit the mod here**, never in a `~/.claude/dev-mods/<session>/` copy,
  which would load a second plugin of the same name. A session whose
  environment was read before the mod existed can still hot-load it: link
  the mod folder into that session's own mods folder (`ln -s
  <checkout>/mods/<name> ~/.claude/dev-mods/<session id>/<name>`, after
  the `plugin-authoring` skill has loaded there) and answer *Turn them on*;
  a link is watched at the folder it names (`TASK-0181`).
- **A link may not reload.** On 2026-11-03 (`TASK-0217`) a junction from a
  session's dev-mods folder into a Windows checkout kept running code hours
  old after several edits. Copy instead: `python3 scripts/dev-mods.py
  [<mod>...] [--session <id>] [--watch]` mirrors each mod into the newest
  (or the named) session's dev-mods folder as plain files, replacing a link
  it finds there, less tests, preview scenes and the engine's `types/`.
- **One copy per mod.** The desktop app loads the organization library's copy
  of a mod you have installed, and on 2026-11-03 a library task-compass 0.8.0
  drew the pane over the 0.9.1 of a development copy (`claude plugin list`
  said the opposite: it reports the CLI's choice). Where the library copy draws
  over a development copy, turn it off on claude.ai for the length of the live
  check. agent-watch and
  task-compass print their version on the desktop (`AGENT-WATCH 0.8.1` under
  the Sessions table, `COMPASS 0.9.2` after the board's legend), which says
  which copy draws.
- **Why a mod needs `/reload-plugins --force`.** A plain reload is held back
  when it would add or remove a plugin's MCP server, since that rebuilds the
  prompt cache; `--force` applies it anyway (the CLI reference says nothing
  more of the flag). task-compass and task-orchestrator register tools
  (`mcp__task-compass__*`, `mcp__task-orchestrator__*`), so any reload that
  brings them in needs `--force`; switchboard registers none and reloads
  plainly. A landing on `master` that changes a mod's tools is held back the
  same way. Until 2026-12-05 every desktop session needed that forced reload
  before the mods were usable; it stopped after two changes made together
  (`S019.T009`): the four organization-library copies uninstalled on
  claude.ai, and both CLIs (WSL and Windows) updated from 2.1.331 to 2.1.337,
  which takes in 2.1.336's fix for hooks dropped after `/reload-plugins`.
  Which of the two fixed it is not known; the synced copies were still in
  `~/.claude/plugins/synced/` afterwards. If it comes back, check those two
  first, then read the mod's version line to see which copy draws.
- **Check it** with `tests/test-mods.sh`. In WSL it picks the Windows
  `claude.exe` when the WSL `claude` is older than 2.1.308, and that CLI reads
  this checkout over `\\wsl.localhost`. `claude update` upgrades either.
- **Teammates install it from the organization plugin library**; the
  install line is in the mod's `README.md`. After a mod's push is confirmed,
  the agent publishes a changed `version` with `PublishPlugin`; the person's
  yes in its dialog authorizes it (`ADR-0072`). A mod the organization marks
  **Required** (installed for members) cannot be published that way: the tool
  uploads it and refuses (`installs-for-members`), and the person publishes the
  upload from claude.ai (`S019.T034`; task-compass is Required).

## Previewing a mod's panes
`python3 scripts/preview-mods.py` draws each mod's `preview/*.scene.tsx`
scenes in the test kit and writes `build/preview/index.html`: every drawing
(what `ui.drawn()` returned) laid out as the surface would, the desktop as
flexbox at 7.2 by 20 px per cell, the terminal on a character grid with Ink's
wrapping and box-drawing borders, the `Svg` and `Raster` as drawn, a dashed
line where the pane's height ends, and the mod's light theme on a switch. It
approximates the surfaces, for layout and content, not pixels: a last look in
the app stays.

- **A scene** (`TASK-0219`) is a populated pane: `preview/fixtures.ts` holds
  the engine stand-in and the state the mod's tests also use, and the scene
  file names each pane with its default sizes and surfaces, then calls
  `runScenes` from `preview/scene-kit.ts` (a copy of
  `scripts/preview/scene-kit.ts` the script refreshes; never edit the copy).
  One kit test per drawing; a scene throws its drawing, URI-encoded between
  `@@PREVIEW@@` and `@@END@@`, since the kit has no files and drops console
  output, and the script reads it out of the failure. Scenes run in a scratch
  copy of the mod with no tests, so they never slow or fail its suite.
- **Live**: `--serve 8765` serves the page, rebuilds the mod whose files
  changed within a second of a save, and the page reloads itself. On the page
  each drawing has controls: another size, the other surface, and every
  Button is a press; each asks the server (`POST /run`) to draw that scene
  again through the kit, and `Built` returns to the built drawing. In the
  desktop app, a `.claude/launch.json` entry (`"runtimeExecutable":
  "python3", "runtimeArgs": ["scripts/preview-mods.py", "--serve", "8765"],
  "port": 8765`) opens it in the browser pane; a `file://` page there is a
  snapshot that loads no script.
- **Snapshots**: `--snapshot` writes each built drawing, normalised, to
  `mods/<mod>/preview/snapshots/`, committed with the mod; `--check` fails
  on any drawing that differs, naming the first differing path, and the
  served page marks such a drawing CHANGED. A change meant to look different
  is followed by `--snapshot`, which refuses a failed build. The PNG button saves a drawing as a picture
  for a README or a brief.
- **Real data**: task-compass's `Compass pane · this repo` scene reads this
  repo's `.ai/GOALS.md` (`preview/goals.live.ts`, filled in the scratch copy);
  it is shown and never snapshotted (`snapshot: false`), since the board
  changes with every task. The snapshotted scenes draw the pinned
  `preview/goals.fixture.ts`.
- **A new scene**: copy a mod's `preview/` files; `scripts/dev-mods.py`
  never copies `preview/` into a session, so a hooks module must not import
  from it, only tests and scenes may.

## Wiring the `gather_subset` guard into a consuming Ansible repository

`skills/ansible-ops/scripts/gather_subset_guard.py` is a custom
`ansible-lint` rule (`gather-subset-mounts`). It refuses a play that gathers
facts against a hazard-class host without excluding `mounts`. **Nothing in
`ai-toolbox` runs it** — it lints *other* repositories' Ansible content, and
the mandatory gate must stay offline and hermetic (ADR-0009), so
`ansible-lint` is deliberately not a dependency here.

**Why a lint rule rather than a `pre-commit` hook** (TASK-0027): a custom rule
runs wherever `ansible-lint` runs — `pre-commit`, CI, an editor, **and the
pinned ansible MCP server's own lint tool**. A standalone hook fires at commit
time only, so it would not see an agent linting through MCP, which is the case
S6 exists to guard.

### Steps

**1. Copy the rule into a rules directory** in the consuming repo, e.g.
`.ansible-lint-rules/gather_subset_guard.py`. It has no dependencies beyond
`ansible-lint` itself and `PyYAML`.

**2. Enable it in `.ansible-lint`. This is mandatory, not advisory:**

```yaml
profile: production
rulesdir:
  - .ansible-lint-rules
enable_list:
  - gather-subset-mounts
```

**Without `enable_list` the rule is loaded, listed by `-L`, and never
evaluated — at exit 0.** Observed in TASK-0027 and reproduced as a negative
control in `tests/gather-subset-guard.sh`. A lint run that passes is therefore
**not** evidence the rule ran.

**3. Configure it by environment variable, not in `.ansible-lint`:**

```bash
export GATHER_SUBSET_GUARD_HAZARD_GROUPS=pve_cluster
export GATHER_SUBSET_GUARD_INVENTORY=inventory/production.yml
```

Both are comma-separated and optional; defaults are `pve_cluster` and a short
list of common inventory paths. **A `rules:` block will not work** — the
config schema's `$defs.rule` sets `additionalProperties: false` and permits
only `exclude_paths`, so a custom key there is a **fatal** config error
(exit 3, nothing linted). The `get_config()` API exists and the schema forbids
reaching it. Consequence: rule configuration lives outside the committed lint
config and is therefore not reviewable alongside it — an upstream constraint,
not a choice.

**4. Prove it fires before trusting it.** Run
`tests/gather-subset-guard.sh` in *this* repo (manual; needs `ansible-lint`,
reports PASS/FAIL/**SKIP** as three distinct outcomes). Then confirm in the
consuming repo by temporarily flipping a known-safe play to
`gather_facts: true` and checking the rule reports `MISSING EXCLUSION` naming
that host. **Revert the flip.**

### What it proves, and what it does not

It proves a keyword is present in a play whose target resolves into a
configured hazard group. **It does not prove a node cannot hang**: the hazard
is an uninterruptible D-state stat on a wedged clustered filesystem, not
reproducible on demand, so the rule is validated against **syntax**. It also
does not see a play whose `hosts:` is an **undefined Jinja variable** — the
unskippable built-in `syntax-check` fails the file first, so that case is
caught by a different rule with a different message.

## Verifying an MCP server
`tests/validate.sh` checks manifests **statically** — required keys, valid
JSON, name/directory match, destructive capabilities carrying a granted
authorization. It never launches anything.

`tests/smoke-mcp.sh` checks a server **dynamically**: it launches
`launch.command` from the manifest, sends a JSON-RPC `initialize` request
over stdio, and asserts the reply carries `protocolVersion` and a non-empty
`serverInfo.name`, which it prints as evidence.

Deliberately separate, because the two have different properties:

| | validate.sh | smoke-mcp.sh |
|---|---|---|
| Network | never | required (launchers fetch upstream) |
| Runtime | ~0.3s | tens of seconds per server |
| Mandatory gate | yes (Definition of done) | no — run when server wiring changes |

Reading the outcomes:
- **PASS** — started and spoke MCP correctly.
- **FAIL** — started but did not speak MCP correctly. A real defect;
  exit code 1.
- **SKIP** — could not attempt (launcher absent, unsupported transport,
  required env unset). **Not a pass**; exit code stays 0, and the summary
  says so explicitly. Do not read a run of all-SKIP as success.

Only `initialize` is ever sent. Tools are never invoked — ansible's surface
includes playbook execution and OS package installation, and a smoke test
must never be the thing that runs a playbook.

## Verifying an MCP server in an LM Studio app's UI (human procedure)

The one verification step no script can perform. `tests/smoke-mcp.sh`
proves a server *speaks MCP*; it cannot prove the app **lists the server's
tools in its own interface**, because that needs the desktop GUI running.
This procedure exists so that gap is closeable on demand rather than
rediscovered each sprint (TASK-0016).

Status, per client — the two are **not** interchangeable (ADR-0020):

| App | Status |
|---|---|
| Classic LM Studio 0.4.24 | **passed** 2026-09-13 (TASK-0017), `qwen3.8 27b` enumerated the tools |
| **Bionic 1.1.3+5** | **open — never run.** Bionic reading `~/.lmstudio/mcp.json` is inferred from the shared data root, not verified. Version re-read 2026-09-22; was 1.1.1+5 at `TASK-0047` |

**Run this against Bionic.** It is the outstanding human action from
TASK-0047. Both apps may be installed simultaneously (Bionic at
`~/AppData/Local/Programs/Bionic/`, classic at `C:\Program Files\LM Studio\`),
so **note which one you opened** — recording a Bionic pass from a classic
window is the exact error TASK-0047 was written to undo.

Kept as the reference procedure for the next server, and because it caught a
real defect — see step 7.

**1. Add the server entry.** Both apps are installed Windows-side and share
one config, so from WSL the file is at
`/mnt/c/Users/<user>/.lmstudio/mcp.json`. Back it up first, then paste the
`ansible` block from `configs/lm-studio-bionic/README.md` — copy it from
there rather than retyping, so the pinned version stays correct.

**This step is not optional any more.** As of 2026-09-22 that file is
`{"mcpServers": {}}` — an app wrote the config empty on 2026-09-17, cause
unestablished (`TASK-0053`; evidence in the client snapshot). Earlier runs of
this procedure could skip step 1 because the entry was already there. This
one cannot.

If the entry does not appear in Bionic, check whether Bionic has begun
reading `ng-mcp.json` instead: both binaries contain that string literal.
`configs/lm-studio-bionic/README.md` owns its current status — still absent
from disk at the last check, but a `ng-mcp-managed-oauth` credential
directory has since appeared beside it. Finding `ng-mcp.json` live is a real
result — record it there.

**2. Replace `WORKSPACE_ROOT` before starting the app.** A separate step
because skipping it is not hypothetical: the first run of this procedure
left the placeholder in place and the server connected and enumerated every
tool regardless. **Nothing in the connection validates this value** — the
handshake and tool listing never touch the filesystem.

Use an **absolute** path to a real project directory. Never `$HOME`, never
`/`.

**`WORKSPACE_ROOT` bounds filesystem reach only — it is not the server's
whole blast radius.** Corrected by `TASK-0026`; this file was the **fifth**
place repeating the overstatement, and the brief that fixed it had only
predicted four. It bounds `ansible_lint --fix` and
`create_ansible_projects`. It does **not** bound `ade_setup_environment`,
which installs OS packages **system-wide**, nor `ansible_navigator`, which
executes playbooks against **remote managed infrastructure** — and
`ansible_navigator` is **disabled by default** (`TASK-0026`), so it should
not be enabled in the `mcp.json` this procedure writes.

Verify the path exists before continuing:

```
ls -d /your/chosen/workspace     # must succeed
```

**3. Restart the app.** It reads `mcp.json` at startup; an edit made while
running may not be picked up.

**4. Check the tool list.** Open a chat with any loaded model and look at
its tools/integrations panel, or simply ask the model what tools the server
provides. A **pass** is the server present *and* its named tools
enumerated.

**5. Interpret what you see.** These are genuinely different outcomes:

| Observation | Meaning |
|---|---|
| Server listed, tools enumerated | **Pass.** Record it. |
| Server listed, zero tools | Connected but tool discovery failed. Not a pass. |
| Server absent | Config not read, or JSON invalid. Validate the file parses. |
| Error/red indicator | Launch failed — usually `npx` not on the app's PATH. A desktop app does not inherit your shell's PATH. |

Expect the tool **count** to differ by one from the repo's figure if the
server exposes a meta-tool: ansible exposes 10, of which
`list_available_tools` enumerates the other 9, so a model asked to list
"available tools" reasonably reports 9. Reconcile before assuming drift.

**6. Record the result — pass or fail, and name the app and version.**
Update the `Verified (MCP)` row in `configs/lm-studio-bionic/README.md` and
the "Bionic MCP status" section. A failure is a legitimate, useful outcome:
it would mean this repo's wiring is wrong, which is worth knowing. Do not
overwrite the existing handshake-level evidence, and do not overwrite the
classic-0.4.24 attribution; add to it.

**7. Re-check `WORKSPACE_ROOT` after a pass.** Not redundant with step 2 —
this is the step the first run of this procedure needed and did not have.
A pass proves the server *connects*; it proves nothing about the value,
because a nonexistent `WORKSPACE_ROOT` produces an identical-looking pass.
Confirm the path in the live `mcp.json` is the one you intended and that it
exists.

**8. Restore `mcp.json` if this was only a test.** If you do not intend to
keep the server wired, restore your backup — and say so in the record, so
the next reader knows the file's state.

## Adopting the session model

The session operating model (`ADR-0073`) ships in `ai-toolbox-skills` 0.2.14
(project-workflow 13.9.0, after the llm-lab-console pilot, `S019.T038`, and its
second pass, `S019.T050`). A release changes no project (`ADR-0075` clause 4):
each project adopts it in **its own session, in its own repository, as one
task there**. This repository edits no other.

### Once per host (the owner)

- Claude Code: `scripts/install.sh --client claude-code` merges the session
  hooks into `~/.claude/settings.json`, for every project on the host
  (`S019.T038`). The `ai-toolbox-skills` plugin carries the same hooks; use
  one or the other, or each hook runs twice. A session that does not open
  with the "Session start check" note has neither.
- Codex: `scripts/install.sh --client codex`, then trust the three session
  hooks once with `/hooks` (`configs/codex/README.md`).
- OpenCode: `scripts/install.sh --client opencode` writes the start-only
  plugin (`configs/opencode/README.md`, *Session plugin*).
- Pi: `scripts/install.sh --client pi` writes the global extension
  `~/.pi/agent/extensions/project-workflow-session.ts` (`configs/pi/README.md`).
- `scripts/install.sh --status` shows `hooks:session` (Claude Code and Codex),
  `session-plugin` (OpenCode) and `session-extension` (Pi).

#### Stale copies of project-workflow

`doctor.sh` warns `copies:` when a copy a session on this host can load is
at another version than the one running, an owner step; and `vendored:` when
the project vendors one, the agent's step in the task at hand (`S019.T050`).
By kind:

- A **synced plugin** (`~/.claude/plugins/synced/<org>/<plugin>/`) comes
  from claude.ai: the organization library or the account's own uploads.
  Every one is downloaded, but a session loads only those whose
  `<plugin>.meta.json` says `"installation_preference":"auto_install"`; one
  that says `"available"` is not loaded, and `doctor.sh` skips it
  (`S019.T041`). Turn a loaded one off in the organization library on
  claude.ai: it is downloaded again at each launch, so deleting its folder
  does nothing, and `syncClaudeAiPlugins: false` would stop every synced
  plugin, not one.
- A **marketplace plugin** (`~/.claude/plugins/cache/...`): `claude plugin
  uninstall <plugin>`, or update it.
- A **linked skill** (`~/.claude/skills/`, `~/.agents/skills/`,
  `~/.config/opencode/skills/`): pull the ai-toolbox checkout it links to,
  then `scripts/install.sh`.
- A **vendored copy** in a project, which its CI runs: the project's agent
  re-vendors it in its adoption or catch-up task,
  `bash $PW/vendor-skill.sh --into . --dest <its path> --write`.

#### After a release

Each release of project-workflow says in its `CHANGELOG.md` what it asks of
adopted projects, or `nothing to do`; `scripts/check-release-notes.py` fails
a version with no entry. In an adopted project (one with `.templates.lock`),
`doctor.sh` warns `templates: behind` once its copied templates are older
than the running release, and names the command: `bash $PW/update-templates.sh
--into . --write`, in a task of that project. While the rollout is in
progress, template changes are batched: they reach projects only in a
release, so one catch-up task covers several.

#### The desktop app's worktrees

The desktop app on WSL starts each session in `<repo>/.claude/worktrees/<slug>`
on `claude/<slug>`; `ADR-0023`'s hook cannot move it. That is the session's
expected start (`ADR-0023`, amended by `S019.T050`): `worktree.sh list` marks
it `app worktree`, the session works in its task's worktree by path, and
archiving the session does **not** remove it. Afterwards, `bash
$PW/worktree.sh remove <slug>` does, refusing while it holds work.

The scripts below are project-workflow's, run from the installed skill
(`~/.claude/skills/project-workflow/scripts/`, or the client's equivalent);
`PW` stands for that folder.

### Per project (its own agent, one task)

The prompt that sends a project's agent through these steps is
[`playbooks/adopt-session-model.md`](playbooks/adopt-session-model.md),
unchanged for every project.

1. **Be at home first.** `bash $PW/repo-home.sh path` prints the project's
   home. A checkout elsewhere is moved by the owner before adoption (the list
   below); `doctor.sh` stops a session away from home.
2. **Take a task and a worktree**: a brief such as `S###.T###_SessionModel`,
   then `bash $PW/worktree.sh add S###.T###`.
3. **Update the templates**: `bash $PW/update-templates.sh --into . --check`,
   then `--write`. It adds the missing `reference/` files (`session-rules.md`
   among them), updates unedited copies and writes `.templates.lock`. Each
   conflict is written as `<file>.new`: merge it by hand, delete the `.new`,
   then `bash $PW/update-templates.sh --into . --write --accept <path>`.
   Run `--check` until it exits 0.
4. **Sessions folder and gate**: create `<root>/sessions/` if it is missing
   (with a `.gitkeep`). If the project's gate is not found by `worktree.sh`,
   name it in `.ai-workflow.json` as `"session": {"gate": "<script>"}`, or
   as a list of commands, `{"gate": ["<cmd>", "<cmd>"]}`.
5. **`AGENTS.md` fallback**: add, unless it is there, the section the scaffold
   writes:
   ```
   ## Sessions
   Follow `.ai/reference/session-rules.md`. End every task with project-workflow's
   `scripts/handover.sh write` and the task report, committed with the task's last
   commit; a session adapter only reads and checks it. With no adapter, also run
   `scripts/doctor.sh` at the start (exit 2: stop and say why).
   ```
6. **Check**: `bash $PW/doctor.sh` exits 0 or warns only; `doctor.sh --full`
   before the push.
7. **Land it**: one commit naming the task, pushed as that project's rules
   say; end with `bash $PW/handover.sh write --task S###.T### < report`.

Tried on a scratch clone of python-offline-kit (`S020.T011`): `--check` listed
8 `reference/` files to add, 2 empty templates adopted and behind, and
`00.CONVENTIONS.md` as a conflict; `--write` applied them and wrote the
`.new`; `doctor.sh` stopped the clone as away from home, as it should.

### The projects, 2026-12-13

From `repo-home.sh audit` over `~/work`, `~/ai-work` and their Windows
twins (`C:\Users\<user>\work`, `…\ai-work`), and `update-templates.sh
--check` on copies of each project's managed files (`S020.T011`). Homes are
`~/work/<path>`; a Windows-only project's is `C:\Users\<user>\work\<path>`
(the audit prints the WSL form). A duplicate is retired by the owner after
`repo-inventory` shows it holds nothing unpushed; nothing here moves or
deletes a checkout.

| Project (origin path) | Now | Before adoption (owner) | `--check` |
|---|---|---|---|
| `sigmarecon/python-offline-kit` | at home | nothing: adopt now | 10 add, 2 update, 1 conflict |
| `sigmarecon/sigma-website` | at home; GitLab tracker | nothing: adopt now | 2 add, 7 update |
| `sigmarecon/tools/llm-lab-console` | at home | nothing: adopt now | 2 add, 7 update |
| a customer project under `customers/` | at home | nothing: adopt now | 1 add, 5 update |
| `sigmarecon/sysadmin/infrastructure` | `~/work/sigmarecon/sigma-infrastructure`, with four worktrees beside it (`-estate`, `-noredirect`, `-s135`, `-s135t001`) | move it home; move or remove the worktrees into `<home>-worktrees/`; retire the Windows duplicate `C:\…\work\sigma-infrastructure` | 10 add, 1 update, 2 conflicts (Windows copy: 3) |
| `sigmarecon/tools/ai-command-deck` | `~/ai-work/sigmarecon/tools/ai-command-deck`, and a Windows copy under `ai-work` | move one home, retire the other | 10 add, 2 update, 1 conflict (Windows copy: 3 conflicts) |
| `sigmarecon/products/dashboard-studio` (ax206-dashboard) | Windows, `C:\…\ai-work\sigmarecon\ax206-dashboard`; a second clone nested in its `.ai/tmp/` | move it home (Windows form); retire the nested clone | 2 add, 2 update, 9 conflicts |
| arsha-scraper | `~/work/arsha17/tools/arsha-scraper`: a `.ai/` but no git repository | make it a repository with an origin; then it has a home | not run |
| the workstation-admin project named after its host | not found under these roots or the Windows home | say where it is | not run |
| `sigmarecon/tools/ai-toolbox` | `~/work/sigmarecon/ai-toolbox`, the source, adopted by `S020` itself; its recorded exception (`S019.T035`) until it moves | move it home (`S019.T035`); retire the Windows duplicate `C:\…\work\ai-toolbox`; check the leftover worktrees in `ai-toolbox-worktrees/` (`agent-*`, `S019.T021`, `S019.T027`) with `worktree.sh list` | not applicable |

No `.ai/`, so only a move: `sigmarecon/tools/accounting` (Windows),
`sigmarecon/sysadmin/unleashed` and `sigmarecon/tools/ai-command-deck-initial`
(both under `~/ai-work`), and `armandomartires/am-branding` (Windows).
asset-management has no `.ai/` either (`B-062`). None of the projects has the
`AGENTS.md` *Sessions* section yet; the older ones (no `reference/`) lack
`sessions/` too.

## Authenticating a push

There are two remotes (ADR-0028): `origin`, the private project on the
intranet GitLab, and `github`, the public mirror. **Push `origin` only.**
GitLab push-mirrors it to `github`, protected branches only. The mirror is
the estate's since 2026-12-18 (ADR-0028's last amendment): the infrastructure
repository's estate role creates it and holds its GitHub credential, which is
in neither Vault nor this repository. Never
push `github` directly: a diverged branch makes the mirror fail. Here,
`github` is for reading, and needs no token since the repository is public.
Both URLs are token-free and must stay that way, so `origin`'s credential is
supplied per-command, from Vault (ADR-0030; set the host up first, under
*Secrets on a new host*). **Use basic auth, not bearer.** Define this once,
in the shell profile or the session, from the repo root:

```bash
# Run git with one remote's credential, fetched from Vault. The token reaches
# git only through its environment (GIT_CONFIG_*, git >= 2.31) -- never argv,
# where `ps` would show it, and never the calling shell. GIT_TERMINAL_PROMPT=0
# makes a rejected credential fail at once instead of waiting on a username
# prompt that nobody can answer.
vgit() {  # vgit <TOKEN_VAR> <basic-auth-user> <git args...>
  local var=$1 user=$2; shift 2
  python3 skills/vault-secrets/scripts/vault_secrets.py exec "$var" -- \
    env VGIT_VAR="$var" VGIT_USER="$user" GIT_TERMINAL_PROMPT=0 bash -c '
      export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraheader
      GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $(printf "%s:%s" "$VGIT_USER" "${!VGIT_VAR}" | base64 -w0)"
      export GIT_CONFIG_VALUE_0
      exec git "$@"' vgit "$@"
}

# vgit for origin, always over https://. origin is https:// since TASK-0166,
# and then this is plain vgit. A clone still on http:// gets a rewrite for the
# one command; its remote stays as configured. The host comes from the URL, so
# it never has to be written in a tracked file.
vgit_origin() {  # vgit_origin <git args...>
  local url host
  url=$(git remote get-url origin) || return
  case $url in
    http://*)
      host=${url#http://}; host=${host%%/*}
      vgit GITLAB_PUSH_TOKEN git-push \
        -c "url.https://$host/.insteadOf=http://$host/" "$@" ;;
    *) vgit GITLAB_PUSH_TOKEN git-push "$@" ;;
  esac
}

# origin — the project access token, never GITLAB_TOKEN
vgit_origin push origin master
# github — nothing to push: GitLab's mirror carries it
```

**Why an `http://` origin needs the rewrite** (`TASK-0163`, observed 2026-10-11). GitLab
answers `http://` with a 301 to `https://`, and current libcurl does not resend
a custom `Authorization` header (`http.extraheader`) when a redirect changes
scheme or port. Without the rewrite, git gets a 401 after the redirect and asks
for a username: `vgit GITLAB_PUSH_TOKEN git-push push origin master` hung for
over ten minutes inside `git-remote-http`, and with `GIT_TERMINAL_PROMPT=0` it
fails at once with `could not read Username for 'https://…': terminal prompts
disabled`. The token was valid throughout. The rewrite also keeps the token off
the network in cleartext, since the first request is already `https://`
(`TASK-0148`). On the human's decision, this clone's `origin` was re-pointed
to `https://` on 2026-10-11 (`TASK-0166`), so here `vgit_origin` takes its
second branch. Re-point other clones too (below), since `.git/config` is not
tracked.

For a project access token the basic-auth username is ignored, but it must
not be empty. The token lives in Vault, mapped in the per-host
`~/.config/vault/ai-toolbox.map` (TASK-0169), no longer in the shell
profile; that location replaces ADR-0028's 2026-09-30 amendment. A token
still exported somewhere wins over Vault, and `vault_secrets.py check` names
it. **The push token's expiry** is set when the human creates it. The previous
one, due to expire 2027-09-28, was destroyed in SIGMA-infrastructure `S073`, and a new
one replaces it (TASK-0169). To rotate it, create a new
project access token on the project with the same two scopes and Maintainer
role, then run `vault_secrets.py put GITLAB_PUSH_TOKEN`.

**Re-pointing another clone** made before 2026-09-29, whose `origin` is still
GitHub:

```bash
git remote rename origin github
git remote add origin "$GITLAB_URL/sigmarecon/tools/ai-toolbox.git"
git fetch origin && git branch -u origin/master master
```

A clone whose `origin` still names `armando.martires/ai-toolbox`, the path
before 2026-12-17, works through GitLab's redirect, but `repo-home.sh` takes
the home from that URL. Re-point it:

```bash
git remote set-url origin "$GITLAB_URL/sigmarecon/tools/ai-toolbox.git"
```

Without this such a clone keeps pushing to the mirror only. Nothing fails
loudly, since the mirror accepts it, and that is the risk.

**Re-pointing a clone whose `origin` is still `http://`** (any clone made
before 2026-10-11, or from an `http://` `$GITLAB_URL`). The host is read from
the remote itself:

```bash
url=$(git remote get-url origin)
case $url in http://*) git remote set-url origin "https://${url#http://}" ;; esac
vgit_origin ls-remote origin master    # prints master's hash
```

`AUTHORIZATION: bearer $GITHUB_TOKEN` fails against
`github.com/<owner>/<repo>.git` with `remote: invalid credentials`, even
with a token that is valid — `GET /user` returns 200 with the same token
via bearer. GitHub's git-over-HTTPS endpoint wants basic auth with the
token as the password; the bearer form is accepted by the REST API only.
Discovered 2026-09-13 while pushing S5's planning commit, after a failed
push that looked like an expired token and was not.

**Always confirm the push landed by comparing hashes**, never by exit
code (`reference/git-workflow.md`; AGENTS.md's Git rules):

```
git rev-parse HEAD
vgit_origin ls-remote origin master
git ls-remote github master    # the mirror: repeat for a few minutes
```

All three hashes must match. `github` lags `origin` by the mirror's delay,
usually under a minute. If it never catches up, read the mirror's status in
GitLab and report it (the infrastructure repository's `refresh-mirrors`
re-creates it): the usual causes are an expired GitHub token, a branch
pushed to `github` directly, or a token lacking *Workflows* write for a push
that changes `.github/workflows/`. A clone without the `github` remote adds
it token-free: `git remote add github
https://github.com/armandomartires/ai-toolbox.git`. Then check `git remote
-v` is still token-free.

## Verifying remote branch state

`tests/validate.sh` is hermetic and never queries a remote (ADR-0007,
ADR-0009), so no local gate can confirm a claim about GitHub's state. Check
it directly:

```
git ls-remote --symref origin HEAD    # which branch the remote's HEAD points at
git ls-remote --heads origin          # every branch that actually exists
git branch -vv                        # local branches and what they track
```

Current state (verified 2026-09-13): one branch, `master`, and
`default_branch` is `master`. There is no `main`.

**The `auto_init: false` trap.** When creating a repo via the API without
`auto_init`, the response's `default_branch` field reports the *account's
default branch name preference* — typically `main` — even though no ref
exists yet. It describes an intention, not a state. The first branch you
push to an empty repo becomes the default automatically.

TASK-0019 exists because that field was read as fact, producing a
"default-branch mismatch" follow-up for a branch that never existed. If a
rename had been attempted, it would have failed against a nonexistent ref.
When a claim concerns state outside this repo, run one of the commands above
before recording it — and again before acting on it.

## Letting the CI runner sandbox (gates-sandbox)

`gates-sandbox` exits 77 when its runner cannot create user namespaces; since
`S019.T015` that fails the pipeline. On the shared instance runner (tag
`docker`) it always did: Docker's default seccomp profile and its
masked `/proc` paths stop bubblewrap, so the sandbox is never tested. The fix
is not to loosen that runner. sigma-infrastructure's ADR 0035 (amending its
ADR 0020, which keeps the instance runner unprivileged) adds a separate
project runner for ai-toolbox only, tag `userns`: Docker's
default profile plus the namespace syscalls, and a `runc-userns` runtime
without the `/proc` masks. `seccomp=unconfined`, `apparmor=unconfined` and
privileged stay out of reach, and Docker's API refuses
`systempaths=unconfined` anyway.

1. **Owner steps, in sigma-infrastructure** (`S095.T001`, Tier C, its task
   file's *Owner steps*, which give the exact commands): snapshot the
   runner's LXC, mint the `userns` project runner with that repo's
   `mint-runner` tool, apply `playbooks/configure_gitlab_runner.yml` (check
   mode first), then prove the boundary with the check job in that repo's
   `docs/runbooks/gitlab-runners.md`.
2. **Then here:** `gates-sandbox` has `tags: [userns]` since 2026-12-05
   (runner 4 online). A job whose tag no runner serves stays pending and
   holds the pipeline, so if that runner is ever retired, move the tag back
   to `docker` in the same change.

On that runner the job's probe passes and the whole suite is enforced
(`S019.T012`).

## Human approval required for
- Destructive tool capabilities in MCP servers.
- Deleting or rewriting components (see AGENTS.md).
- Publishing the repo, or changing remote visibility. `origin` (GitLab) is
  private; the `github` mirror is already public (TASK-0123), and making
  anything public is not meaningfully reversible. A GitLab project must not be
  made more visible than `private` without the human's authorization.

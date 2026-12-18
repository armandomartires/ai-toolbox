# Pi wiring

What `scripts/install.sh --client pi` writes (`S019.T059`, `ADR-0077`), when
`~/.pi/agent` exists. Pi is a client for skills and the session adapter only.
Sources of truth live elsewhere and win any disagreement. Tested with Pi
1.10.0 (`@earendil-works/pi-coding-agent`, 2026-12-18); its docs are
`docs/skills.md`, `docs/extensions.md` and `docs/security.md` in that package.

| What | Where | How |
|------|-------|-----|
| Skills | `~/.agents/skills/<name>/`, the Agent Skills folder Pi reads | the same files the Codex row writes there (copies with the Claude-only keys stripped), so Pi never sees a name twice; Pi keeps the first of two with one name and warns |
| Session adapter | `~/.pi/agent/extensions/project-workflow-session.ts`, for every project | one entry re-exporting the installed skill's `project-workflow/adapters/pi/session-model.ts` by its absolute path; written while `project-workflow` is selected and installed, removed when it is not; a file of that name this repo did not write is left alone. `--status` reports it as `session-extension` |
| Agents | none | no role is emitted for Pi |
| Mods | none | no Pi port |
| MCP servers | none | `scripts/install.sh` wires none into Pi |

## Session adapter

On `session_start` (reason `startup`, `new`, `resume` or `fork`, not `reload`)
the extension runs the Claude Code adapter's `session-start.sh`, the one owner
of that text (`doctor.sh`'s lines, the stop instruction when it exits 2, the
task's last handover), with the hook input on stdin, and keeps the answer. Pi
has no hook that turns a command's output into context, so on the first
user-typed `before_agent_start` (`event.messageType` is `"user"`) it returns the
text once as a hidden custom message (`customType: "project-workflow-session"`,
`display: false`); a run a custom message started does not take it. On
`session_shutdown` with reason `quit` (Ctrl+C, Ctrl+D, SIGHUP, SIGTERM) it runs
`session-end.sh`, which only flags a missing handover on stderr. A failing or
silent script injects nothing and the agent carries on: an extension error is
logged, it cannot block. Both scripts are silent outside a repository with the
`.ai/` layer. There is no check before a push.

The entry is global on purpose: a project's `.pi/extensions/` loads only after
the project is trusted (`docs/extensions.md`, `docs/security.md`), and an
extension runs with the person's full permissions, so nothing is written into a
project. Extensions load through jiti, so the TypeScript needs no build.

**Trade-off.** Pi reads the stripped copies, so Pi's own `disable-model-invocation` is lost for the hand-invoked skills (`vault-secrets`, `unattended-ops`): Pi may select them on its own. Codex's `agents/openai.yaml` switch stays in the shared folder, and Pi ignores it (`ADR-0077`).

**Not wired:** agents, mods and MCP servers. Pi's own `docs/mcp.md` is the way
to add one, by hand, and `ansible` and `gates` stay unwired here as in the
other clients that have no per-agent way to withhold a destructive tool.

### ansible (external — `mcp-servers/ansible/server.json`)

> **Not wired into this client.** It has destructive tools and a required
> `WORKSPACE_ROOT`; see `configs/claude-code/README.md`'s section.

### gates (authored — `mcp-servers/gates/pyproject.toml`)

> **Not wired into this client.** It starts gate commands, which makes it
> destructive by design; see `configs/claude-code/README.md` and ADR-0063.

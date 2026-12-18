# 0077 — Pi is a client, for skills and the session adapter

**Status**: accepted
**Date**: 2026-12-18
**Sprint / task**: `S019_PostS18`, `S019.T059`
**Amends**: `ADR-0073` clause 7

## Context

`ADR-0073` clause 7 left Pi out until the owner made it a client, and ad-hoc 080 held what was known: Pi's extensions get `session_start` and `session_shutdown`, and context goes in through `before_agent_start`, not stdout. On 2026-12-18 the owner declared Pi a client (owner, 2026-12-18).

Read that day in Pi 1.10.0's package docs (`extensions.md`, `skills.md`, `security.md`, `configuration.md`) and its `dist/core/extensions/types.d.ts`: Pi reads Agent Skills from `~/.agents/skills/` and keeps the first of two skills with one name, with a warning; an extension in `~/.pi/agent/extensions/` loads globally, a project's `.pi/extensions/` only after the project is trusted; extensions load through jiti and run with the person's permissions; `session_start` carries `reason` (`startup`, `reload`, `new`, `resume`, `fork`), `session_shutdown` carries `reason` (`quit`, `reload`, `new`, `resume`, `fork`), and `before_agent_start` carries `messageType` (`"user"` or `"custom"`) and may return a `message` that joins the session.

## Decision

1. **Pi is a client for skills and the session adapter only.** No agent roles are emitted for it, there is no mods port and no MCP target. Each of those is its own decision when the owner wants it.
2. **Skills go to `~/.agents/skills`, not `~/.pi/agent/skills`.** It is the Agent Skills folder Pi reads and the Codex row's target; the `pi` row in `install.sh`'s `CLIENTS` table writes the same stripped copies there, so a name is never seen twice whether or not Codex is also installed. The row's parent, which must exist, is `~/.pi/agent`.
3. **One global extension entry runs the session scripts.** `install.sh --client pi` writes `~/.pi/agent/extensions/project-workflow-session.ts`, a re-export of the installed skill's `adapters/pi/session-model.ts`, while `project-workflow` is selected and installed, and removes it when not; a file this repo did not write is left alone. Nothing is written into a project.
4. **The adapter calls the Claude Code adapter's scripts.** On `session_start` (not `reload`) it runs `session-start.sh` and keeps the text; the first user-typed `before_agent_start` returns it once as a hidden custom message; on `session_shutdown` with reason `quit` it runs `session-end.sh`, best effort. A failing script injects nothing. Both scripts are silent outside a repository with the `.ai/` layer, so a global entry is safe.
5. **Tested with Pi 1.10.0.** The adapter's header and `configs/pi/README.md` name it; a later Pi is read again before the adapter is trusted with it.
6. **`ADR-0073` clause 7 is amended**: Pi is a client, as clause 6's fourth harness, with the scope above.

## Alternatives considered

- **Install skills to `~/.pi/agent/skills`.** Rejected: with Codex installed the same skill would be found in two folders and Pi would warn of a duplicate on each start.
- **Per-project `.pi/extensions/`.** Rejected: loads only after the project is trusted, and writes into every project.
- **Add Pi to `emit-agents.py` with all roles refused, as for Codex.** Rejected: no role format for Pi has been read or tested; the `install.sh` row takes no agents target (`-`) instead.
- **Inject through `session_start`'s own context.** Not offered: the event cannot return a message; `before_agent_start` is the documented way.

## Consequences

- A host that installs for both Codex and Pi deploys the shared folder once per run; the pi row also applies Codex's `agents/openai.yaml` switch, harmless to Pi, so `--client pi` alone never undoes it.
- **Accepted trade-off:** Pi gets the stripped copies, so Pi's own `disable-model-invocation` (honoured by Pi 1.10.0, `skills.md`) is lost for the hand-invoked skills (`vault-secrets`, `unattended-ops`): Pi may select them on its own. A shared stripped copy cannot keep the key for Pi; a separate `~/.pi/agent/skills` folder would, at the cost of Pi's duplicate warnings.
- Pi's session end is the `quit` shutdown only; a session replaced with `/new` or `/resume`, or a crash, runs no end check, and the `AGENTS.md` fallback line stays the backstop.
- The text arrives with the first typed prompt, not at start, and is stored in the session as a hidden message.
- Removing `project-workflow`'s skill copy by hand leaves a dangling entry; Pi logs the failed load and goes on, and re-running `install.sh --client pi` repairs or removes it.

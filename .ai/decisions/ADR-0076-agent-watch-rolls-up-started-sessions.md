# 0076 — agent-watch rolls up the sessions a session started

**Status**: accepted
**Date**: 2026-12-16
**Sprint / task**: `S019_PostS18`, `S019.T054`

## Context

The desktop app lets Claude start other sessions (`start_session`, or a card the person starts), nested in the sidebar. `ADR-0044` left them undrawn because no engine call lists sessions, so a coordinating session's pane read `0/3 STEPS`, 0 agents, $5.38 while the six sessions below it had spent another $27.31. On 2026-12-16 the owner asked that each session's pane include every session below it, and that the sunburst keep each sub-session and all it started in one slice, adding rings.

Seen that day: `$.store` is the plugin's, shared by every session on the host, and each session already keeps its rows there (`keep.ts`); `CLAUDE_CODE_HOST_SESSION_ID` is the app's id (`local_…`) of a session; and in auto mode a mod's `$.mcp.call('ccd_session_mgmt', 'list_sessions', { linked: true })` answers without a prompt, in 3 to 6 seconds, each row with `sessionId`, `title`, `startedBy`, `state`, `live` and `isArchived`.

## Decision

1. **The app says who started whom; the store says what each one did.** The links come from `list_sessions` (linked, archived included), and the rows from the shared store, joined by the app's session id, which each session now writes beside its rows.
2. **A session writes only its own rows, never a total.** Every pane adds up its own rows and those of every session below it when it draws, so nothing is counted twice at any level.
3. **One slice per sub-session, sized by what it holds.** A sub-session is a session arc inside its parent's span, and everything it owns or started is drawn further out within that span. While a session has sub-sessions, a span is shared in proportion to the outermost arcs below each child, so every one of those gets the same angle; tokens and state still never size an arc. Without sub-sessions `ADR-0046`'s equal shares stand.
4. **The band counts what the centre counts** (`S011.T029`), sub-sessions included, and never says `ALL DONE` while one of them runs.
5. **What belongs to this session stays its own**: toasts, the status line and `/agent-watch cost`.

## Alternatives considered

- **Record links from the `start_session` tool call.** Rejected: a session the person starts from a card does not pass through that call.
- **Each session writes its subtree's total for its parent to read.** Rejected: a closed session's total goes stale, and the parent could draw no arcs from it.
- **Equal shares at every level.** Built first and rejected on the owner's real tree (2026-12-16): a branch holding four of the six sub-sessions got half the turn at ring 1 but a few degrees by ring 3, too thin to read or press.
- **Read the engine's session files under `~/.claude/sessions`.** Rejected: undocumented, and they hold no parent.

## Consequences

- Only sessions on the same host that load the same copy of the mod are joined: a Windows or cloud session below a WSL one is drawn by name, without figures.
- Where the app's tools are missing (a terminal session) nothing changes: the pane draws this session alone.
- A parent that is open keeps its sub-sessions' rows past the one-week expiry by renewing them.
- Replaces `ADR-0044`'s consequence that sessions started with `start_session` are not drawn.

#!/usr/bin/env bash
# Claude Code SessionEnd: on a task's branch, say on stderr when its handover
# (.ai/sessions/<task-id>.md) is missing or stale (S020.T007, ADR-0073
# clause 4). The session is over, so it only flags: writing the handover is
# the agent's last step, never this hook's. Bounded at 2 s, inside Codex's
# 3 s budget for SessionEnd; always exit 0.
# Tested with Claude Code 2.1.337 and Codex 0.154.0 (2026-12-13).
set -uo pipefail
. "$(dirname "$0")/common.sh"
in_project || exit 0
branch="$(git -C "$HOOK_CWD" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
[[ "$branch" =~ ^agent/([A-Za-z0-9._-]+/)?S[0-9]{3}\.T[0-9]{3} ]] || exit 0
if command -v timeout >/dev/null 2>&1; then t=(timeout 2); else t=(); fi
msg="$("${t[@]}" bash "$SCRIPTS/handover.sh" -C "$HOOK_CWD" check 2>&1)"
rc=$?
[ "$rc" -eq 0 ] || echo "${msg:-handover.sh check exit $rc} (next time end with: handover.sh write)" >&2
exit 0

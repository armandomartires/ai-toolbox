#!/usr/bin/env bash
# Claude Code PreToolUse (Bash): before the session's first `git push`, run
# `doctor.sh --full`, which adds the full Vault check (S020.T007, ADR-0073
# clause 5). Once per session: a stamp in the worktree's git dir. A failing
# check is told to the model as additionalContext; this hook never denies,
# asks or allows, so the user's own permission rules still decide.
# Tested with Claude Code 2.1.337 (2026-12-13). Codex 0.154.0 runs it too,
# from ~/.codex/hooks.json, on the same input (S020.T008).
set -uo pipefail
. "$(dirname "$0")/common.sh"
cmd="$(hook_field tool_input.command)"
# A push: `git ... push`, or a wrapper such as vgit_origin push.
grep -qE '(^|[;&|(`[:space:]])(git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?|[A-Za-z_]*git[A-Za-z_]*)[[:space:]]+push([[:space:]]|$)' <<<"$cmd" || exit 0
in_project || exit 0
gd="$(git -C "$HOOK_CWD" rev-parse --absolute-git-dir 2>/dev/null)" || exit 0
stamp="$gd/project-workflow-doctor-full.${HOOK_SESSION:-nosession}"
[ -e "$stamp" ] && exit 0
out="$(bash "$SCRIPTS/doctor.sh" -C "$HOOK_CWD" --full --quiet 2>&1)"; rc=$?
: > "$stamp" 2>/dev/null
[ "$rc" -eq 0 ] && exit 0
python3 -c 'import json,sys
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
  "additionalContext": "Before this session'"'"'s first push, project-workflow'"'"'s doctor.sh --full reported (exit %s):\n%s\nReport these to the owner; the push itself was not blocked." % (sys.argv[1], sys.argv[2])}}))' "$rc" "$out"
exit 0

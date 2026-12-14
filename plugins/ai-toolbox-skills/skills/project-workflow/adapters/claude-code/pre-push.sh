#!/usr/bin/env bash
# Claude Code PreToolUse (Bash): before the session's first `git push`, run
# `doctor.sh --full`, which adds the full Vault check (S020.T007, ADR-0073
# clause 5). Once per session: a stamp in the worktree's git dir. A failing
# check is told to the model as additionalContext; this hook never denies,
# asks or allows, so the user's own permission rules still decide.
# The check runs in the folder the push names (S019.T052).
# Tested with Claude Code 2.1.337 (2026-12-13). Codex 0.154.0 runs it too,
# from ~/.codex/hooks.json, on the same input (S020.T008).
set -uo pipefail
. "$(dirname "$0")/common.sh"
cmd="$(hook_field tool_input.command)"
# A push: `git ... push`, or a wrapper such as vgit_origin push.
grep -qE '(^|[;&|(`[:space:]])(git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?|[A-Za-z_]*git[A-Za-z_]*)[[:space:]]+push([[:space:]]|$)' <<<"$cmd" || exit 0
# Check where the push runs, not where the session sits: a session starts in
# the desktop app's worktree and pushes from its task's, by `cd <path> && git
# push` or `git -C <path> push` (S019.T052). The last such folder before the
# push, relative to the session's; one outside a repository is ignored.
pushdir="$(python3 - "$cmd" "$HOOK_CWD" <<'PY' 2>/dev/null
import os, re, shlex, sys
cmd, cwd = sys.argv[1], sys.argv[2]
d = cwd
try:
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=";&|()")
    lex.whitespace_split = True
    toks = list(lex)
except ValueError:
    toks = []
def resolve(p):
    p = os.path.expanduser(os.path.expandvars(p))
    return os.path.normpath(os.path.join(d, p))
i = 0
while i < len(toks):
    t = toks[i]
    if t == "cd" and i + 1 < len(toks) and not re.fullmatch(r"[;&|()]+", toks[i + 1]):
        d = resolve(toks[i + 1]); i += 2; continue
    if re.fullmatch(r"[A-Za-z_]*git[A-Za-z_]*", t):
        j, gdir = i + 1, None
        while j + 1 < len(toks) and toks[j] == "-C":
            gdir = resolve(toks[j + 1]) if gdir is None else os.path.join(gdir, toks[j + 1]); j += 2
        if j < len(toks) and toks[j] == "push":
            print(gdir or d); sys.exit(0)
    i += 1
print(cwd)
PY
)"
if [ -n "$pushdir" ] && [ "$pushdir" != "$HOOK_CWD" ] && git -C "$pushdir" rev-parse --git-dir >/dev/null 2>&1; then
  HOOK_CWD="$pushdir"
fi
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

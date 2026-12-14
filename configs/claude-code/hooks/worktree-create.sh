#!/usr/bin/env bash
# Claude Code WorktreeCreate hook (ADR-0023, TASK-0261).
#
# Claude Code's own worktrees default to <repo>/.claude/worktrees/<slug>,
# INSIDE the repo. This hook replaces that: it makes the sibling worktree
# project-workflow's `worktree.sh add <slug>` makes, on branch agent/<slug>.
#
# Contract: the hook JSON arrives on stdin (`name`, a slug like
# bold-oak-a3f2, and `cwd`); the LAST stdout line is the worktree's absolute
# path. Everything else goes to stderr. The hook has no task id, so the
# branch is agent/<slug>; when the task is known, use
# `worktree.sh add S###.T###` instead.
#
# WORKTREE_SKIP_GATE=1: the gate probe in `add` takes minutes, and this hook
# must answer inside its timeout. The \r strips matter on Windows, where the
# python3 launcher writes CRLF.
set -uo pipefail
input=$(cat)
command -v python3 >/dev/null 2>&1 || { echo "worktree-create: python3 is not on PATH" >&2; exit 1; }
name=$(python3 -c 'import json,sys
d=json.load(sys.stdin)
v=d.get("name", "")
sys.stdout.write(v if isinstance(v, str) else "")' <<<"$input") || { echo "worktree-create: stdin is not JSON" >&2; exit 1; }
name=${name%$'\r'}
case "$name" in
  ""|*[!a-zA-Z0-9._-]*|-*|.|..)
    echo "worktree-create: invalid worktree name '$name' (need [A-Za-z0-9._-])" >&2; exit 1 ;;
esac
# The repository is $CLAUDE_PROJECT_DIR when it names one (empty from the
# desktop app), else the checkout this hook ships in. The script is
# project-workflow's, beside this hook, so a project needs no copy of its own
# (S020.T003, ADR-0073).
toolbox="$(cd "$(dirname "$0")/../../.." && pwd)"
repo="${CLAUDE_PROJECT_DIR:-}"
{ [ -n "$repo" ] && git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; } || repo="$toolbox"
wt_sh="$toolbox/skills/project-workflow/scripts/worktree.sh"
[ -f "$wt_sh" ] || { echo "worktree-create: no $wt_sh" >&2; exit 1; }
# Start the worktree at the HEAD of the checkout that asked for it (the
# input's `cwd`), so an isolated subagent spawned from a session worktree
# sees that session's commits, not the main checkout's master (S019.T008).
# Only when `cwd` is a checkout of this same repository; otherwise the main
# checkout's HEAD, passed explicitly: worktree.sh's own default fetches and
# takes origin's trunk (S019.T038), too slow for this hook's timeout.
cwd=$(python3 -c 'import json,sys
d=json.load(sys.stdin)
v=d.get("cwd", "")
sys.stdout.write(v if isinstance(v, str) else "")' <<<"$input")
cwd=${cwd%$'\r'}
from=()
main_head=$(git -C "$repo" rev-parse --verify --quiet HEAD) || main_head=""
if [ -n "$cwd" ] && [ -d "$cwd" ]; then
  theirs=$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || theirs=""
  ours=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || ours=""
  if [ -n "$theirs" ] && [ "$theirs" = "$ours" ]; then
    head=$(git -C "$cwd" rev-parse --verify --quiet HEAD) && from=(--from "$head")
  elif [ -n "$theirs" ]; then
    echo "worktree-create: cwd $cwd is another repository ($theirs, not $ours); starting at the main checkout's HEAD" >&2
  fi
fi
[ ${#from[@]} -eq 0 ] && [ -n "$main_head" ] && from=(--from "$main_head")
WORKTREE_NO_FETCH=1 WORKTREE_SKIP_GATE=1 bash "$wt_sh" -C "$repo" add "$name" ${from[@]+"${from[@]}"} >&2 || exit 1
# Ask git where it put it, in the host's own path form.
main=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)
main="${main%/.git}"
if command -v cygpath >/dev/null 2>&1; then main=$(cygpath -m "$main"); fi
path="$(dirname "$main")/$(basename "$main")-worktrees/$name"
if command -v cygpath >/dev/null 2>&1; then path=$(cygpath -w "$path"); fi
echo "$path"

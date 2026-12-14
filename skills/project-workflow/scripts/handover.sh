#!/usr/bin/env bash
# One task's handover: <root>/sessions/<S###.T###>.md, the task report of its
# latest session end, rewritten at each one (ADR-0073 clause 4 in ai-toolbox).
#
# Usage:
#   handover.sh [-C <dir>] write [--task S###.T###] [--agent TEXT] < report
#       The report on stdin is the five-line task report, in order:
#       Result:, Changed: (more lines indented under it), Verified:, Pushed:,
#       Next:. Anything else is refused (exit 2) and the file is untouched.
#       The task defaults to the one an agent/S###.T### (or
#       agent/<tool>/S###.T###) branch names; the agent
#       to $HANDOVER_AGENT.
#   handover.sh [-C <dir>] read [--task S###.T###]
#       Print a task's handover; with no task, the newest one (by its last
#       commit, an uncommitted one by its file time). Exit 1 when there is none.
#   handover.sh [-C <dir>] check [--task S###.T###]
#       Exit 0 when the handover is written and nothing was committed on this
#       branch after it; exit 1, saying "missing" or "stale", otherwise. Run it
#       on the task's own branch, before landing or parking.
#
# Owned by project-workflow: run it from the installed skill. The root is
# .ai-layout.json's `root`, else .ai/. Commit the file with the task's last
# commit, or park it as its own merge request (reference/session-rules.md).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

TARGET="$(pwd)"
if [ "${1:-}" = "-C" ]; then
  [ -n "${2:-}" ] || { echo "handover.sh: -C needs a directory" >&2; exit 2; }
  TARGET="$2"; shift 2
fi
usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; }
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  write|read|check) ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

task=""; agent="${HANDOVER_AGENT:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --task) task="${2:-}"; shift 2 ;;
    --agent) [ "$cmd" = write ] || { echo "handover.sh: --agent is for write" >&2; exit 2; }
             agent="${2:-}"; shift 2 ;;
    *) echo "handover.sh: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

top=$(git -C "$TARGET" rev-parse --show-toplevel 2>/dev/null) || {
  echo "handover.sh: not inside a git repository ($TARGET)" >&2; exit 2; }
cd "$top" || exit 2
root=$(python3 -c 'import json,sys
try: v=json.load(open(".ai-layout.json")).get("root",".ai/")
except FileNotFoundError: v=".ai/"
except Exception as e: sys.exit("handover.sh: .ai-layout.json does not parse: %s" % e)
sys.stdout.write(v.rstrip("/") if isinstance(v,str) and v else ".ai")') || exit 2
dir="$root/sessions"
branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)

ID_RE='^S[0-9]{3}\.T[0-9]{3}$'
if [ -z "$task" ] && [[ "$branch" =~ ^agent/([A-Za-z0-9._-]+/)?(S[0-9]{3}\.T[0-9]{3}) ]]; then
  task="${BASH_REMATCH[2]}"
fi
if [ -n "$task" ] && ! [[ "$task" =~ $ID_RE ]]; then
  echo "handover.sh: '$task' is not a task id (S###.T###)" >&2; exit 2
fi

case "$cmd" in
write)
  [ -n "$task" ] || { echo "handover.sh: name the task with --task S###.T### (the branch '${branch:-detached}' does not)" >&2; exit 2; }
  report=$(tr -d '\r' | python3 -c '
import re, sys
lines = sys.stdin.read().split("\n")
lines = [l.rstrip() for l in lines]
while lines and lines[0].strip() in ("", "```"): lines.pop(0)
while lines and lines[-1].strip() in ("", "```"): lines.pop()
want = ["Result:", "Changed:", "Verified:", "Pushed:", "Next:"]
seen, out = [], []
for l in lines:
    m = re.match(r"^(Result|Changed|Verified|Pushed|Next):\s+\S", l)
    if m:
        seen.append(m.group(1) + ":")
    elif l.startswith(" ") and l.strip() and seen and seen[-1] == "Changed:":
        pass
    else:
        sys.exit("handover.sh: not a task report line: %r\n  the report is five lines: %s" % (l, " ".join(want)))
    out.append(l)
if seen != want:
    missing = [w for w in want if w not in seen]
    sys.exit("handover.sh: the report needs %s, once each and in that order (missing: %s)"
             % (" ".join(want), " ".join(missing) or "none, but out of order or repeated"))
sys.stdout.write("\n".join(out))
') || exit 2
  mkdir -p "$dir" || exit 2
  f="$dir/$task.md"; tmp="$f.tmp.$$"
  {
    printf '# %s — Handover\n\n' "$task"
    printf -- '- Date: %s\n' "$(date '+%Y-%m-%d %H:%M %Z')"
    printf -- '- Branch: %s\n' "${branch:-detached at $(git rev-parse --short HEAD 2>/dev/null)}"
    printf -- '- Agent: %s\n\n' "${agent:-not given}"
    printf '```\n%s\n```\n' "$report"
  } > "$tmp" || { rm -f "$tmp"; exit 2; }
  # The schema owns the shape: a file it refuses is never left in place.
  if ! chk=$(bash "$HERE/check-artifact.sh" "$tmp" --schema "$HERE/../schemas/session.md" 2>&1); then
    rm -f "$tmp"; printf '%s\n' "$chk" >&2
    echo "handover.sh: the handover does not meet schemas/session.md; nothing written" >&2; exit 2
  fi
  mv "$tmp" "$f" || { rm -f "$tmp"; exit 2; }
  echo "handover.sh: wrote $f" >&2
  ;;
read)
  if [ -z "$task" ]; then
    best=""; bt=0
    for f in "$dir"/S[0-9][0-9][0-9].T[0-9][0-9][0-9].md; do
      [ -f "$f" ] || continue
      if [ -n "$(git status --porcelain -- "$f")" ]; then t=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f")
      else t=$(git log -1 --format=%ct -- "$f"); fi
      [ "${t:-0}" -gt "$bt" ] && { bt="$t"; best="$f"; }
    done
    [ -n "$best" ] || { echo "handover.sh: no handover under $dir" >&2; exit 1; }
    cat "$best"
  else
    f="$dir/$task.md"
    [ -f "$f" ] || { echo "handover.sh: no handover for $task ($f)" >&2; exit 1; }
    cat "$f"
  fi
  ;;
check)
  [ -n "$task" ] || { echo "handover.sh: name the task with --task S###.T### (the branch '${branch:-detached}' does not)" >&2; exit 2; }
  f="$dir/$task.md"
  [ -f "$f" ] || { echo "handover.sh: $task: missing ($f) - write it with handover.sh write"; exit 1; }
  if [ -n "$(git status --porcelain -- "$f")" ]; then
    echo "handover.sh: $task: current (written, not yet committed)"; exit 0
  fi
  last=$(git log -1 --format=%H -- "$f")
  after=$(git rev-list --count "$last..HEAD" 2>/dev/null || echo 0)
  if [ "$after" -gt 0 ]; then
    echo "handover.sh: $task: stale - $after commit(s) on ${branch:-HEAD} after it; write it again"; exit 1
  fi
  echo "handover.sh: $task: current"
  ;;
esac

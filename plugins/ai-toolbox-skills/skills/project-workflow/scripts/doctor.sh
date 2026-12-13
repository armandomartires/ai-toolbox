#!/usr/bin/env bash
# Check a session's environment at its start (ADR-0073 clause 5 in ai-toolbox).
#
# Usage: doctor.sh [-C <dir>] [--full] [--quiet]
#
# One line per failed check, `STOP|WARN <check>: <what>. FIX (agent|owner): <how>`.
#   STOP (exit 2), the agent stops and says why:
#     - the session is not at the repository root;
#     - the repository is not at its home, ~/work/<full GitLab path>
#       (repo-home.sh, ADR-0074), unless .ai-workflow.json's
#       session.home_exception records why.
#   WARN (exit 1), the agent goes on and reports it:
#     - the session is not in its task's worktree (agent/S###.T###), or is in
#       a harness-made one (.claude/worktrees/, claude/*);
#     - tracker.sh check fails; .ai-layout.json or .ai-workflow.json does not
#       parse or is refused by ai_index.py; the repository has no origin;
#     - Vault, where the project uses it (secrets.conf backend vault, or a
#       secrets.map with no secrets.conf): `vault_secrets.py reach`, which
#       sends no token and creates none.
#   --full adds `vault_secrets.py check` (a login; names only), for on demand
#   and before a session's first push.
# Exit 0 when every check passes, 64 on a usage error. Nothing it prints holds
# a secret value or a token: it never reads one, and prints only the scripts'
# own one-line answers. vault_secrets.py is the vault-secrets skill's, beside
# this one ($DOCTOR_VAULT_SECRETS overrides). Owned by project-workflow.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TARGET="$(pwd)"; full=0; quiet=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || { echo "doctor.sh: -C needs a directory" >&2; exit 64; }; TARGET="$2"; shift 2 ;;
    --full) full=1; shift ;;
    --quiet) quiet=1; shift ;;
    -h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "doctor.sh: unknown argument '$1'" >&2; sed -n '4p' "$0" | sed 's/^# //' >&2; exit 64 ;;
  esac
done
for v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do unset "$v"; done

stops=0; warns=0
stop() { echo "STOP $1"; stops=$((stops + 1)); }
warn() { echo "WARN $1"; warns=$((warns + 1)); }
finish() {
  if [ "$quiet" = 0 ] || [ $((stops + warns)) -gt 0 ]; then
    [ "$stops" -gt 0 ] && echo "doctor.sh: stop - $stops check(s) say this session must not go on; $warns warning(s)"
    [ "$stops" -eq 0 ] && [ "$warns" -gt 0 ] && echo "doctor.sh: $warns warning(s); go on and report them"
    [ $((stops + warns)) -eq 0 ] && echo "doctor.sh: ok"
  fi
  [ "$stops" -gt 0 ] && exit 2
  [ "$warns" -gt 0 ] && exit 1
  exit 0
}

cwd=$(cd "$TARGET" 2>/dev/null && pwd -P) || { stop "root: $TARGET does not exist. FIX (agent): start in the repository root"; finish; }
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || {
  stop "root: $cwd is not in a git repository. FIX (agent): start the session in the repository root"; finish; }
top=$(cd "$top" && pwd -P)
[ "$cwd" = "$top" ] || stop "root: the session is in $cwd, below the root. FIX (agent): cd $top and start again there"
common=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
main=$(cd "$(dirname "$common")" && pwd -P)
branch=$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null || echo "")

# home: repo-home.sh's own rule, on the main checkout. The exception may also
# be recorded in the session's own tree, which can be ahead of the main one.
home_out=$(bash "$HERE/repo-home.sh" audit --max-depth 0 "$main" 2>/dev/null); home_rc=$?
if [ "${home_out%% *}" = away ] && [ "$top" != "$main" ]; then
  exc=$(python3 -c 'import json,sys
try: v=json.load(open(sys.argv[1])).get("session",{}).get("home_exception","")
except Exception: v=""
print(v if isinstance(v,str) else "")' "$top/.ai-workflow.json")
  [ -n "$exc" ] && home_out="exception $main — $exc"
fi
case "$home_out" in
  away*) stop "home: $main is not at its home, ${home_out##* → }. FIX (owner): move the checkout there (repo-home.sh path), or record why in .ai-workflow.json session.home_exception" ;;
  no-origin*) warn "home: $main has no forge origin, so no home to check. FIX (owner): add the origin remote" ;;
  exception*) [ "$quiet" = 0 ] && echo "note home: recorded exception - ${home_out#* — }" ;;
  "") [ "$home_rc" -eq 0 ] || warn "home: repo-home.sh audit failed (exit $home_rc). FIX (agent): run repo-home.sh path and report" ;;
esac

# the task's worktree
case "$top" in
  */.claude/worktrees/*) warn "worktree: $top is an app-made worktree, not the task's. FIX (agent): worktree.sh add S###.T### and work in that path (session-rules.md)" ;;
  *) [[ "$branch" =~ ^agent/S[0-9]{3}\.T[0-9]{3} ]] \
       || warn "worktree: on ${branch:-a detached HEAD}, not a task's branch agent/S###.T###. FIX (agent): worktree.sh add S###.T### and work there" ;;
esac

# tracker and config
tr_out=$(bash "$HERE/tracker.sh" check --repo "$top" 2>&1) || warn "tracker: $(printf '%s' "$tr_out" | head -1). FIX (owner): correct tracker.conf"
cfg_out=$(python3 - "$top" "$HERE" 2>&1 <<'PY'
import json, os, sys
repo, here = sys.argv[1], sys.argv[2]
p = os.path.join(repo, ".ai-layout.json")
if os.path.isfile(p):
    try:
        json.load(open(p, encoding="utf-8"))
    except ValueError as e:
        sys.exit(".ai-layout.json does not parse: %s" % e)
sys.dont_write_bytecode = True
sys.path.insert(0, here)
import ai_index
try:
    ai_index.load_config(repo)
except ai_index.Refusal as e:
    sys.exit(str(e))
PY
) || warn "config: $(printf '%s' "$cfg_out" | tail -1). FIX (agent): correct the file (references/generated-sections.md)"

# Vault, only where the project uses it
uses_vault=0
if [ -f "$top/secrets.conf" ]; then
  grep -qE '^[[:space:]]*backend[[:space:]]*=[[:space:]]*vault[[:space:]]*$' "$top/secrets.conf" && uses_vault=1
elif [ -f "$top/secrets.map" ]; then
  uses_vault=1
fi
if [ "$uses_vault" = 1 ]; then
  vs="${DOCTOR_VAULT_SECRETS:-$HERE/../../vault-secrets/scripts/vault_secrets.py}"
  if [ ! -f "$vs" ]; then
    warn "vault: the project uses Vault but the vault-secrets skill is not installed beside this one. FIX (owner): install it (scripts/install.sh)"
  else
    reach=$(cd "$top" && python3 "$vs" reach 2>&1) \
      || warn "vault: $(printf '%s' "$reach" | head -1). FIX (owner): check VAULT_ADDR, the network and VAULT_CACERT"
    if [ "$full" = 1 ]; then
      chk=$(cd "$top" && python3 "$vs" check 2>&1); crc=$?
      [ "$crc" -eq 0 ] || warn "vault: vault_secrets.py check failed (exit $crc): $(printf '%s' "$chk" | tail -1). FIX (owner): log in (vault_secrets.py login) or fix the map"
    fi
  fi
fi
finish

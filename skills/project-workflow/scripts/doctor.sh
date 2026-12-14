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
#     - the session is in a worktree not on a task's branch (agent/S###.T###
#       or agent/<tool>/S###.T###);
#     - the session is in the main checkout and that checkout is off its
#       default branch, has uncommitted changes, or is behind the last-fetched
#       origin/<default> (S019.T038);
#     - copies of project-workflow a session can load, or one vendored in the
#       repository, differ in version from the one running (S019.T038); a
#       synced plugin only "available" to install is not loaded (S019.T041);
#     - tracker.sh check fails; .ai-layout.json or .ai-workflow.json does not
#       parse or is refused by ai_index.py; the repository has no origin;
#     - Vault, where the project uses it (secrets.conf backend vault, or a
#       secrets.map with no secrets.conf): `vault_secrets.py reach`, which
#       sends no token and creates none.
#   NOTE (no effect on the exit), what the session does next: in a clean main
#   checkout up to date on its default branch, or in a harness-made worktree
#   (.claude/worktrees/), make the task's worktree with worktree.sh add.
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
    -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "doctor.sh: unknown argument '$1'" >&2; sed -n '4p' "$0" | sed 's/^# //' >&2; exit 64 ;;
  esac
done
for v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do unset "$v"; done

stops=0; warns=0
stop() { echo "STOP $1"; stops=$((stops + 1)); }
warn() { echo "WARN $1"; warns=$((warns + 1)); }
note() { [ "$quiet" = 1 ] || echo "note $1"; }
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

# the task's worktree. A session that starts in the main checkout or in an
# app-made worktree is expected (session-rules.md): a note says what to do,
# and only a main checkout that is off its default branch, dirty or behind
# warns, because a fresh session there sees neither the new templates nor the
# last handover (S019.T038, from the llm-lab-console pilot).
trunk=$(git -C "$top" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) && trunk="${trunk#origin/}"
if [ -z "$trunk" ]; then
  if git -C "$top" show-ref --verify --quiet refs/heads/main; then trunk=main; else trunk=master; fi
fi
case "$top" in
  */.claude/worktrees/*) note "worktree: $top is an app-made worktree, not the task's: run worktree.sh add S###.T### and work in that path; never edit this one; archiving the session leaves it, worktree.sh remove <slug> clears it after (session-rules.md)" ;;
  "$main")
    why=""
    [ "$branch" = "$trunk" ] || why="on ${branch:-a detached HEAD}, not $trunk"
    [ -z "$(git -C "$top" status --porcelain --untracked-files=no 2>/dev/null | head -1)" ] || why="${why:+$why; }uncommitted changes"
    behind=""
    if git -C "$top" show-ref --verify --quiet "refs/remotes/origin/$trunk"; then
      behind=$(git -C "$top" rev-list --count "$trunk..origin/$trunk" 2>/dev/null || echo "")
      [ "${behind:-0}" -eq 0 ] 2>/dev/null || why="${why:+$why; }$trunk is $behind commit(s) behind the last-fetched origin/$trunk"
    fi
    if [ -n "$why" ]; then
      warn "main checkout: $why, so a session started here misses the current templates and handovers. FIX (owner): git -C $main switch $trunk && git -C $main pull --ff-only"
    else
      note "worktree: the main checkout, clean on $trunk${behind:+ and up to date with the last fetch}: run worktree.sh add S###.T### before changing anything, and work in that path"
    fi ;;
  *) [[ "$branch" =~ ^agent/([A-Za-z0-9._-]+/)?S[0-9]{3}\.T[0-9]{3} ]] \
       || warn "worktree: on ${branch:-a detached HEAD}, not a task's branch agent/S###.T### (or agent/<tool>/S###.T###). FIX (agent): worktree.sh add S###.T### and work there" ;;
esac

# copies of project-workflow (S019.T038): every one a session on this host can
# load, and one vendored in this repository, against the one running. In the
# pilot four were visible at once (13.5.0, a 9.0.0 vendored copy CI ran, and
# two synced plugin copies) and nothing said so.
ver_of() { sed -n 's/^[[:space:]]*version:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' "$1" 2>/dev/null | head -1; }
running="$(ver_of "$HERE/../SKILL.md")"
if [ -n "$running" ]; then
  diff=""; vend=""
  copies=$(
    for f in "$HOME/.claude/skills/project-workflow/SKILL.md" \
             "$HOME/.agents/skills/project-workflow/SKILL.md" \
             "$HOME/.config/opencode/skills/project-workflow/SKILL.md" \
             "$HOME"/.claude/plugins/synced/*/*/skills/project-workflow/SKILL.md \
             "$HOME"/.claude/plugins/cache/*/*/*/skills/project-workflow/SKILL.md; do
      [ -f "$f" ] && printf '%s\n' "$f"
    done
    git -C "$top" ls-files -- '*project-workflow/SKILL.md' 2>/dev/null | sed "s|^|$top/|"
  )
  while IFS= read -r f; do
    v=$(ver_of "$f"); [ -n "$v" ] && [ "$v" != "$running" ] || continue
    # A synced plugin is downloaded whether or not it is on; its <plugin>.meta.json
    # says "available" when a session does not load it (S019.T041).
    case "$f" in "$HOME"/.claude/plugins/synced/*)
      meta="${f%/skills/project-workflow/SKILL.md}.meta.json"
      grep -qE '"installation_preference" *: *"available"' "$meta" 2>/dev/null && continue ;;
    esac
    # The repository's prefix comes off before $HOME becomes ~, or under $HOME
    # neither case below matches (S019.T051).
    d=${f%/SKILL.md}
    # One in this repository is the agent's to re-vendor, in the task at hand
    # (S019.T050); one on the host is the owner's.
    # The skill's own source (ai-toolbox's skills/project-workflow, with no
    # VENDORED.md) is neither: it is the release being made.
    case "$f" in "$top"/*)
      d=${d#"$top"/}
      [ "$d" = skills/project-workflow ] && [ ! -f "$top/$d/VENDORED.md" ] && continue
      vend="${vend:+$vend, }$v at $d"; continue ;;
    esac
    d=${d/#$HOME/\~}
    diff="${diff:+$diff, }$v at $d"
  done <<<"$copies"
  [ -z "$diff" ] || warn "copies: project-workflow $running is running, but $diff. FIX (owner): turn a synced plugin off in the claude.ai organization library, and update or remove the others (runbook, Stale copies of project-workflow)"
  [ -z "$vend" ] || warn "vendored: project-workflow $running is running, but this repository vendors $vend. FIX (agent): in this task, bash $HERE/vendor-skill.sh --into . --dest <its path> --write, then the gate"
fi

# templates (S019.T050): an adopted project (it has a templates lock) whose
# copied templates are behind the running release. One command catches up;
# the skill's CHANGELOG.md says what each release asks of adopted projects.
pw_root=$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("root",".ai").strip("/") or ".ai")
except Exception: print(".ai")' "$top/.ai-layout.json" 2>/dev/null)
if [ -n "$running" ] && [ -f "$top/${pw_root:-.ai}/.templates.lock" ]; then
  lockv=$(sed -n 's/^skill-version //p' "$top/${pw_root:-.ai}/.templates.lock" | head -1)
  ut=$(bash "$HERE/update-templates.sh" --into "$top" --check 2>&1) ||
    warn "templates: behind project-workflow $running (lock ${lockv:-unknown}): $(printf '%s' "$ut" | tail -1 | sed 's/^update-templates.sh: //'). FIX (agent): in a task, bash $HERE/update-templates.sh --into . --write (what each release asks: $(cd "$HERE/.." && pwd)/CHANGELOG.md)"
fi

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

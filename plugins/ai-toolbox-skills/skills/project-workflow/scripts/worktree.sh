#!/usr/bin/env bash
# Manage one git worktree per agent session, so two sessions never share a
# working tree or an index.
#
# Usage:
#   worktree.sh [-C <dir>] <command> ...
#                                     -C: act on the repository at <dir>,
#                                     else the one the current folder is in
#   worktree.sh add <S###.T###|name> [--from <rev>]
#                                     create (or report) the worktree; a task id
#                                     gets <root>-worktrees/<id> on branch
#                                     agent/<id> (agent/<tool>/<id> with
#                                     session.branch_tool), and an existing
#                                     branch is resumed, not recreated; a new
#                                     branch starts at <rev>, else at
#                                     origin/<trunk> after a fetch
#   worktree.sh list                  every worktree; marks the main checkout,
#                                     a harness's own (app worktree), other
#                                     NESTED ones and foreign branch prefixes
#   worktree.sh remove <name|path>    remove it (a name, or a path to ANY
#                                     worktree: claude/*, codex/*, detached),
#                                     refusing if work would be lost; a name
#                                     is looked up beside the repository, then
#                                     among the app's (.claude/worktrees/)
#
# Owned by project-workflow (ADR-0073 in ai-toolbox): run it from the installed
# skill in any project. The trunk is origin/HEAD's branch, else main, else
# master. The gate probe runs .ai-workflow.json's `session.gate` (a script
# path, or a list of commands run in order with bash -c), else
# tests/validate.sh where it exists; with neither it reports no gate.
# WORKTREE_NO_FETCH=1 skips add's fetch (offline; the last-fetched ref).
#
# WHY: a shared index is a single mutable resource with no locking between
# sessions. On 2026-09-23 two sessions in one checkout cost real work twice -
# TASK-0068 had to renumber, and TASK-0069 found sixteen of another session's
# files staged mid-commit-preparation. The failure mode is not a merge
# conflict; it is one session committing another's half-finished work, which
# no gate can detect. See ai-toolbox's ADR-0023.
#
# BRANCHES ARE NOT OPTIONAL HERE: git refuses to check out the same branch in
# two worktrees, so each gets `agent/<name>`. Land with a rebase onto the
# trunk, then the project's own landing step (a push, or a merge request). The
# main checkout keeps the trunk and is never a session's worktree.
set -uo pipefail
# The caller's cwd, before any cd: a relative `remove <path>` is theirs.
CALLER_PWD=$(pwd)
TARGET="$CALLER_PWD"
if [ "${1:-}" = "-C" ]; then
  [ -n "${2:-}" ] || { echo "worktree.sh: -C needs a directory" >&2; exit 2; }
  TARGET="$2"; shift 2
fi
# REPO is the MAIN checkout, resolved through git's common dir from the
# repository being acted on, never from where this file sits: the skill is
# installed outside every project, and from a nested (.claude/worktrees/X) or
# sibling worktree the common dir still names the main checkout (TASK-0261).
common=$(git -C "$TARGET" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || {
  echo "worktree.sh: not inside a git repository ($TARGET)" >&2; exit 1; }
REPO="${common%/.git}"
# Spell REPO the way `git worktree list` does, or the `worktree $path`
# matches below never succeed. Git for Windows prints C:/Users/..., while Git
# Bash's `pwd -P` says /c/Users/... - every `remove` then failed with "no such
# worktree" there. `pwd -W` exists only in MSYS/Git Bash; on Linux and WSL it
# fails and REPO is `pwd -P`, the form git prints on those hosts.
# `cygpath -m` gives exactly that C:/ form for the path git handed back.
if command -v cygpath >/dev/null 2>&1; then REPO=$(cygpath -m "$REPO"); fi
cd "$REPO" || exit 1
# The trunk: what origin/HEAD names, else main, else master.
TRUNK=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) && TRUNK="${TRUNK#origin/}"
if [ -z "$TRUNK" ]; then
  if git show-ref --verify --quiet refs/heads/main; then TRUNK=main; else TRUNK=master; fi
fi
BRANCH_PREFIX="agent/"
# Sibling of the repo, never inside it: validate.sh and sync-registry.sh glob
# component directories, and `git status` would see a nested tree. Keeping it
# outside removes the whole class rather than guarding each case.
WT_ROOT="$(dirname "$REPO")/$(basename "$REPO")-worktrees"

# Site values from the main checkout's .ai-workflow.json "session" (S019.T038).
session_value() {  # session_value <key>: a string as is, a list one item a line
  python3 - "$1" <<'PY' 2>/dev/null
import json, sys
try:
    v = json.load(open(".ai-workflow.json")).get("session", {}).get(sys.argv[1], "")
except Exception:
    v = ""
if isinstance(v, list):
    sys.stdout.write("\n".join(c for c in v if isinstance(c, str)))
elif isinstance(v, str):
    sys.stdout.write(v)
PY
}

usage() { sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; }

name_ok() {
  case "$1" in
    ""|*[!a-zA-Z0-9._-]*) return 1 ;;
    -*|.|..) return 1 ;;
    *) return 0 ;;
  esac
}

cmd="${1:-}"; shift 2>/dev/null || true

case "$cmd" in
  add)
    name="${1:-}"
    name_ok "$name" || { echo "worktree.sh: need a name of [A-Za-z0-9._-]" >&2; exit 2; }
    shift
    # --from <rev>: where a NEW branch starts. Without it, origin's trunk after
    # a fetch, never the main checkout's HEAD: that checkout may sit on an old
    # branch (the llm-lab-console pilot, S019.T038). The WorktreeCreate hook
    # passes the spawning checkout's HEAD, so an isolated subagent starts
    # where its session stands, not at master (S019.T008).
    from=""
    if [ "${1:-}" = "--from" ]; then
      [ -n "${2:-}" ] || { echo "worktree.sh: --from needs a revision" >&2; exit 2; }
      from=$(git rev-parse --verify --quiet "${2}^{commit}") || {
        echo "worktree.sh: --from '${2}' is not a commit in this repository" >&2; exit 2; }
      shift 2
    fi
    [ $# -eq 0 ] || { echo "worktree.sh: unexpected argument '$1'" >&2; exit 2; }
    path="$WT_ROOT/$name"
    # session.branch_tool (S019.T038): agent/<tool>/<name>, the form an
    # infrastructure merge service may expect; the task id stays the last
    # segment, where doctor.sh and handover.sh find it. A branch made before
    # the value was set is resumed under its old name.
    tool=$(session_value branch_tool)
    branch="$BRANCH_PREFIX$name"
    if [ -n "$tool" ]; then
      name_ok "$tool" || { echo "worktree.sh: session.branch_tool '$tool' is not a name of [A-Za-z0-9._-]" >&2; exit 2; }
      git show-ref --verify --quiet "refs/heads/$branch" || branch="$BRANCH_PREFIX$tool/$name"
    fi

    # Refuse to nest, even if someone edits WT_ROOT later.
    case "$path" in
      "$REPO"/*) echo "worktree.sh: refusing to create a worktree inside the repo ($path)" >&2; exit 2 ;;
    esac

    if git worktree list --porcelain | grep -Fqx "worktree $path"; then
      echo "worktree.sh: already exists: $path (branch $branch)"
      exit 0
    fi

    # S###.T### (ADR-0066) is the task form: one branch per
    # task, so a later session on the same task continues it. Any other name is
    # allowed (tests, probes, hook slugs) but is not a task branch.
    case "$name" in
      S[0-9][0-9][0-9].T[0-9][0-9][0-9]) ;;
      *) echo "note: not a task branch; land or remove it the same day (ADR-0023 clause 4)" ;;
    esac

    mkdir -p "$WT_ROOT" || exit 1
    if git show-ref --verify --quiet "refs/heads/$branch"; then
      echo "resuming existing branch $branch"
      if [ -n "$from" ] && [ "$(git rev-parse "refs/heads/$branch")" != "$from" ]; then
        echo "note: ignoring --from $from; the existing branch keeps its own commits"
      fi
      git worktree add "$path" "$branch" || exit 1
    else
      if [ -z "$from" ]; then
        if git remote get-url origin >/dev/null 2>&1; then
          if [ "${WORKTREE_NO_FETCH:-}" != 1 ] &&
             ! GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never timeout 60 \
               git -c credential.interactive=never fetch -q origin </dev/null >/dev/null 2>&1; then
            echo "note: git fetch origin failed; starting from the last-fetched origin/$TRUNK"
          fi
          from=$(git rev-parse --verify --quiet "refs/remotes/origin/$TRUNK^{commit}") ||
            echo "note: no origin/$TRUNK; starting from the main checkout's HEAD"
        fi
        [ -n "$from" ] || from=$(git rev-parse --verify --quiet "HEAD^{commit}")
      fi
      git worktree add -b "$branch" "$path" ${from:+"$from"} || exit 1
    fi

    # A worktree whose gate cannot run is worse than no worktree, so say
    # plainly whether it can. Checked by running it, not by testing -x:
    # /mnt/c reports every file 0777 regardless of the recorded mode.
    # WORKTREE_SKIP_GATE=1 skips the probe: the gate takes minutes, and the
    # Claude Code WorktreeCreate hook must answer well inside its timeout.
    # The gate is .ai-workflow.json's session.gate, else tests/validate.sh.
    gatecmd=$(cd "$path" && session_value gate)
    gatelist=$(cd "$path" && python3 -c 'import json
try: v=json.load(open(".ai-workflow.json")).get("session",{}).get("gate","")
except Exception: v=""
print("list" if isinstance(v,list) else "")' 2>/dev/null)
    [ -z "$gatecmd" ] && [ -f "$path/tests/validate.sh" ] && gatecmd="tests/validate.sh"
    if [ "${WORKTREE_SKIP_GATE:-}" = 1 ]; then
      gate="not probed (WORKTREE_SKIP_GATE=1)"
    elif [ -z "$gatecmd" ]; then
      gate="no gate declared (.ai-workflow.json session.gate, or tests/validate.sh)"
    elif [ "$gatelist" = list ]; then
      # A list (S019.T038): each command with bash -c, in order, stopping at
      # the first that fails; a project whose gate is its CI's commands.
      gate="" n=0
      while IFS= read -r c; do
        [ -n "$c" ] || continue
        n=$((n + 1))
        if ! (cd "$path" && bash -c "$c" >/dev/null 2>&1); then
          gate="command $n '$c' DOES NOT PASS - investigate before working here"; break
        fi
      done <<<"$gatecmd"
      [ -n "$gate" ] || gate="$n command(s) from session.gate pass"
    elif (cd "$path" && "./$gatecmd" >/dev/null 2>&1); then
      gate="$gatecmd runs as a bare path"
    elif (cd "$path" && bash "$gatecmd" >/dev/null 2>&1); then
      gate="NEEDS 'bash $gatecmd' - the bare path is not executable here"
    else
      gate="$gatecmd DOES NOT PASS - investigate before working here"
    fi

    echo
    echo "  worktree : $path"
    echo "  branch   : $branch"
    echo "  gate     : $gate"
    echo
    echo "  cd \"$path\""
    echo "  # ... work, commit as usual; the pre-commit hook runs here too ..."
    echo "  git fetch origin && git rebase origin/$TRUNK"
    echo "  # then land it as the project does: a push, or a merge request"
    ;;

  list)
    git worktree list --porcelain | awk -v repo="$REPO" '
      function emit() {
        if (p == "") return
        m = ""
        app = 0
        if (p == repo) m = "   <- main checkout"
        else if (index(p, repo "/.claude/worktrees/") == 1) { app = 1; m = "   <- app worktree (expected start; never work in it)" }
        else if (index(p, repo "/") == 1) m = "   <- NESTED (inside the repo; ADR-0023 forbids this)"
        if (p != repo && !app && b != "(detached)" && index(b, "agent/") != 1) m = m "   <- foreign prefix"
        printf "  %-60s %s%s\n", p, b, m
      }
      /^worktree /{p=substr($0,10)}
      /^branch /{b=substr($0,8); sub("refs/heads/","",b)}
      /^detached$/{b="(detached)"}
      /^$/{emit(); p="";b=""}
      END{emit()}'
    ;;

  remove)
    arg="${1:-}"
    [ -n "$arg" ] || { echo "worktree.sh: need a worktree name or path" >&2; exit 2; }
    case "$arg" in
      */*|*\\*|.|..)
        # A path, absolute or relative: spelled the way git prints it.
        # Relative to where the caller stood, not to REPO (cd'd above).
        if (cd "$CALLER_PWD" && [ -d "$arg" ]); then
          path=$(cd "$CALLER_PWD" && cd "$arg" && { pwd -W 2>/dev/null || pwd -P; })
        else
          path="$arg"
        fi
        path="${path%/}" ;;
      *)
        name_ok "$arg" || { echo "worktree.sh: need a name of [A-Za-z0-9._-] or a path" >&2; exit 2; }
        path="$WT_ROOT/$arg"
        # A harness's own worktree (the desktop app's .claude/worktrees/<slug>),
        # by name too: archiving a session leaves it behind (S019.T050).
        if ! git worktree list --porcelain | grep -qxF "worktree $path" &&
           git worktree list --porcelain | grep -qxF "worktree $REPO/.claude/worktrees/$arg"; then
          path="$REPO/.claude/worktrees/$arg"
        fi ;;
    esac

    # What git itself says this worktree is: its branch, or detached, and
    # whether it is locked. Not agent/<name>: claude/*, codex/* and detached
    # worktrees exist too.
    info=$(git worktree list --porcelain | awk -v t="$path" '
      /^worktree /{cur=substr($0,10); f=(cur==t); if(f)found=1}
      f && /^branch /{b=substr($0,8); sub("refs/heads/","",b)}
      f && /^detached$/{b="(detached)"}
      f && /^locked/{l=1}
      END{if(!found)exit 3; print b; print l+0}') || {
      echo "worktree.sh: no such worktree: $path" >&2; exit 2; }
    branch=$(sed -n 1p <<<"$info")
    locked=$(sed -n 2p <<<"$info")
    [ "$branch" = "(detached)" ] && branch=""
    [ "$path" = "$REPO" ] && { echo "worktree.sh: refusing to remove the main checkout" >&2; exit 2; }
    if [ "$locked" = 1 ]; then
      echo "worktree.sh: $path is locked; run: git worktree unlock \"$path\" first" >&2
      exit 1
    fi

    # Only branches this workflow creates are ever deleted, never a trunk.
    case "$branch" in
      master|main|"$TRUNK") bad=1 ;;
      ""|agent/*|claude/*|codex/*|worktree-*) bad=0 ;;
      *) bad=1 ;;
    esac
    if [ "$bad" = 1 ]; then
      echo "worktree.sh: REFUSING to remove $path" >&2
      echo "  branch '$branch' is not agent/, claude/, codex/ or worktree-*; remove it by hand" >&2
      exit 1
    fi

    # Uncommitted or unlanded work is the thing worth refusing over. Report
    # it and stop; --force is the caller's explicit decision, not a default.
    #
    # "Unlanded" means commits unique to THIS branch - reachable from it and
    # from neither the trunk nor origin's. Comparing against origin's trunk
    # alone reports a false positive: a fresh worktree inherits whatever the
    # main checkout has not pushed yet, which is not this session's work and
    # not this session's problem. Observed while verifying TASK-0070.
    dirty=$(cd "$path" && git status --porcelain | wc -l)
    # A missing trunk or origin trunk must not read as "nothing ahead".
    tip="${branch:-HEAD}"
    ahead=$(git -C "$path" rev-list --count "$tip" --not "$TRUNK" "origin/$TRUNK" 2>/dev/null) || {
      echo "worktree.sh: REFUSING to remove $path" >&2
      echo "  cannot tell whether commits are landed (is $TRUNK or origin/$TRUNK missing? git fetch origin)" >&2
      exit 1; }
    if [ "$dirty" -ne 0 ] || [ "$ahead" -ne 0 ]; then
      echo "worktree.sh: REFUSING to remove $path" >&2
      [ "$dirty" -ne 0 ] && echo "  $dirty uncommitted change(s)" >&2
      [ "$ahead" -ne 0 ] && echo "  $ahead commit(s) on ${branch:-detached HEAD} not yet on origin/$TRUNK" >&2
      echo "  Land or discard them first, then re-run." >&2
      exit 1
    fi

    git worktree remove "$path" || exit 1
    rmdir "$WT_ROOT" 2>/dev/null || true

    # Not `git branch -d`: it asks whether the branch is merged into HEAD, and
    # after the documented landing the main checkout's trunk is behind
    # origin's, so -d refused every time while this line still claimed
    # the branch was gone (B-049, TASK-0135). The question that matters is
    # whether the branch's tip is already on the trunk or origin's; if it
    # is, -D loses nothing. Report what happened, never what was intended.
    if [ -z "$branch" ]; then
      echo "worktree.sh: removed $path (detached HEAD, no branch to delete)"
    elif ! git show-ref --verify --quiet "refs/heads/$branch"; then
      echo "worktree.sh: removed $path (branch $branch did not exist)"
    elif { git merge-base --is-ancestor "$branch" "$TRUNK" 2>/dev/null ||
           git merge-base --is-ancestor "$branch" "origin/$TRUNK" 2>/dev/null; } &&
         git branch -D "$branch" >/dev/null; then
      echo "worktree.sh: removed $path and branch $branch"
    else
      echo "worktree.sh: removed $path, but KEPT branch $branch:" >&2
      echo "  its tip is on neither $TRUNK nor origin/$TRUNK, or the delete failed." >&2
      exit 1
    fi
    ;;

  ""|-h|--help|help) usage ;;
  *) echo "worktree.sh: unknown command '$cmd'" >&2; usage >&2; exit 2 ;;
esac

#!/usr/bin/env bash
# Prove scripts/worktree.sh's `remove` offline (TASK-0135, B-049), and, since
# TASK-0261, `add`'s task form, `remove` by path for any branch prefix, REPO
# resolution from a worktree, and the Claude Code WorktreeCreate/Remove hooks
# in configs/claude-code/hooks/.
#
# Builds a throwaway repository with a bare `origin`, copies the script into
# it, and walks the landing procedure the runbook documents: work in a
# worktree, push its branch to origin/master, leave the main checkout's
# `master` behind, then `remove`. Hermetic: a mktemp directory, local git
# only, no network; tests/validate.sh runs it.
#
# THE CASE THAT MATTERS is W1: after a normal landing, `git branch -d` refuses
# (the branch is not merged into the main checkout's HEAD), and the script
# used to print "removed ... and branch ..." anyway.
#
# WHAT THIS PROVES: the branch is deleted exactly when its work is already on
# master or origin/master, the message matches what happened, and unlanded
# work is still refused.
# WHAT IT DOES NOT PROVE: behaviour on /mnt/c, where the real repo lives;
# the fixture is on the Linux side for speed.
#
# Usage: tests/test-worktree.sh [path/to/worktree.sh]   (a copy, for red proofs)
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
# The owner is project-workflow's copy (S020.T003, ADR-0073); scripts/worktree.sh
# is ai-toolbox's caller of it, proven by M4.
script="${1:-$here/skills/project-workflow/scripts/worktree.sh}"
[ -f "$script" ] || { echo "FAIL: no script at $script"; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

has_s() { [[ "$1" == *"$2"* ]]; }
fails=0; cases=0
check() {  # check <name> <condition-exit-status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}

git init -q --bare -b master "$tmp/origin.git"
git init -q -b master "$tmp/repo"
cd "$tmp/repo" || exit 1
mkdir -p scripts tests
# As in ai-toolbox: scripts/worktree.sh is the caller, the skill's copy the owner.
cp "$here/scripts/worktree.sh" scripts/worktree.sh
mkdir -p skills/project-workflow/scripts && cp "$script" skills/project-workflow/scripts/worktree.sh
printf '#!/bin/sh\nexit 0\n' > tests/validate.sh
mkdir -p configs/claude-code/hooks
cp "$here"/configs/claude-code/hooks/*.sh configs/claude-code/hooks/
chmod +x scripts/worktree.sh tests/validate.sh
git add -A && git commit -qm init
git remote add origin "$tmp/origin.git"
git push -q origin master
git fetch -q origin

wt="$tmp/repo-worktrees"

# W1: the documented landing. The worktree's commit reaches origin/master; the
# main checkout's master stays behind it.
scripts/worktree.sh add w1 >/dev/null 2>&1
(cd "$wt/w1" && echo a > a && git add a && git commit -qm a \
  && git push -q origin HEAD:master) >/dev/null 2>&1
git fetch -q origin
out="$(scripts/worktree.sh remove w1 2>&1)"; rc=$?
check "W1 remove exits 0 after landing" "$rc" "$out"
git show-ref --verify --quiet refs/heads/agent/w1; gone=$?
check "W1 landed branch agent/w1 is deleted" "$([ "$gone" -ne 0 ]; echo $?)" "$out"
check "W1 message claims the branch only if it is gone" \
  "$( { [ "$gone" -ne 0 ] || ! grep -q 'and branch agent/w1' <<<"$out"; }; echo $?)" "$out"
check "W1 worktree directory is gone" "$([ ! -e "$wt/w1" ]; echo $?)"

# W2: work merged into the local master but not pushed is still safe to drop
# the branch for - its commits are on master.
git merge -q --ff-only origin/master >/dev/null 2>&1
scripts/worktree.sh add w2 >/dev/null 2>&1
(cd "$wt/w2" && echo b > b && git add b && git commit -qm b) >/dev/null 2>&1
git merge -q --ff-only agent/w2 >/dev/null 2>&1
out="$(scripts/worktree.sh remove w2 2>&1)"; rc=$?
check "W2 branch merged into local master is deleted" \
  "$( [ "$rc" -eq 0 ] && ! git show-ref --verify --quiet refs/heads/agent/w2; echo $?)" "$out"

# W3: unlanded work is refused, and nothing is removed.
scripts/worktree.sh add w3 >/dev/null 2>&1
(cd "$wt/w3" && echo c > c && git add c && git commit -qm c) >/dev/null 2>&1
out="$(scripts/worktree.sh remove w3 2>&1)"; rc=$?
check "W3 unlanded commit makes remove exit 1" "$([ "$rc" -eq 1 ]; echo $?)" "$out"
check "W3 refusal keeps the branch and the worktree" \
  "$(git show-ref --verify --quiet refs/heads/agent/w3 && [ -d "$wt/w3" ]; echo $?)"
check "W3 refusal says why" "$(grep -q 'REFUSING' <<<"$out"; echo $?)" "$out"

# W4: the task form. `add S001.T001` makes agent/S001.T001 at <root>-worktrees/
# S001.T001 and is silent about "not a task branch".
out="$(scripts/worktree.sh add S001.T001 2>&1)"; rc=$?
check "W4 add S001.T001 creates branch and sibling worktree"   "$( [ "$rc" -eq 0 ] && git show-ref --verify --quiet refs/heads/agent/S001.T001 && [ -d "$wt/S001.T001" ]; echo $?)" "$out"
check "W4 task form prints no free-name note" "$(! grep -q 'not a task branch' <<<"$out"; echo $?)" "$out"
out="$(scripts/worktree.sh add free1 2>&1)"
check "W4 free name prints the ADR-0023 note" "$(grep -q 'not a task branch' <<<"$out"; echo $?)" "$out"
git worktree remove "$wt/free1" >/dev/null 2>&1; git branch -D agent/free1 >/dev/null 2>&1

# W4b: the sprint form (ADR-0066): `add S012.T001` makes agent/S012.T001 and
# prints no "not a task branch" note; a near miss still does.
out="$(scripts/worktree.sh add S012.T001 2>&1)"; rc=$?
check "W4b add S012.T001 creates branch and sibling worktree"   "$( [ "$rc" -eq 0 ] && git show-ref --verify --quiet refs/heads/agent/S012.T001 && [ -d "$wt/S012.T001" ]; echo $?)" "$out"
check "W4b sprint form prints no free-name note" "$(! grep -q 'not a task branch' <<<"$out"; echo $?)" "$out"
scripts/worktree.sh remove S012.T001 >/dev/null 2>&1
out="$(scripts/worktree.sh add S12.T1 2>&1)"
check "W4b S12.T1 (not three digits) is a free name" "$(grep -q 'not a task branch' <<<"$out"; echo $?)" "$out"
scripts/worktree.sh remove S12.T1 >/dev/null 2>&1
out="$(scripts/worktree.sh add TASK-0001 2>&1)"
check "W4b TASK-0001 (the retired form) is a free name" "$(grep -q 'not a task branch' <<<"$out"; echo $?)" "$out"
scripts/worktree.sh remove TASK-0001 >/dev/null 2>&1

# W5: adding again reports the existing worktree; with the worktree gone but
# the branch kept, it says it is resuming that branch.
out="$(scripts/worktree.sh add S001.T001 2>&1)"; rc=$?
check "W5 second add reports already exists"   "$( [ "$rc" -eq 0 ] && grep -q 'already exists' <<<"$out"; echo $?)" "$out"
git worktree remove "$wt/S001.T001" >/dev/null 2>&1
out="$(scripts/worktree.sh add S001.T001 2>&1)"; rc=$?
check "W5 add on an existing branch says resuming"   "$( [ "$rc" -eq 0 ] && grep -q 'resuming existing branch agent/S001.T001' <<<"$out"; echo $?)" "$out"
scripts/worktree.sh remove S001.T001 >/dev/null 2>&1

# W6: a worktree made by plain git, on a foreign prefix, is removed by PATH and
# its branch deleted; list flags the prefix.
git worktree add -q -b codex/x "$wt/cx" >/dev/null 2>&1
out="$(scripts/worktree.sh list 2>&1)"
check "W6 list flags a foreign prefix" "$(grep 'codex/x' <<<"$out" | grep -q 'foreign prefix'; echo $?)" "$out"
out="$(scripts/worktree.sh remove "$wt/cx" 2>&1)"; rc=$?
check "W6 remove <path> removes a codex/ worktree and its branch"   "$( [ "$rc" -eq 0 ] && [ ! -e "$wt/cx" ] && ! git show-ref --verify --quiet refs/heads/codex/x; echo $?)" "$out"
git worktree add -q --detach "$wt/dt" >/dev/null 2>&1
out="$(scripts/worktree.sh remove "$wt/dt" 2>&1)"; rc=$?
check "W6 remove <path> removes a detached worktree" "$( [ "$rc" -eq 0 ] && [ ! -e "$wt/dt" ]; echo $?)" "$out"

# W7: an unpushed commit on a foreign-prefix worktree is refused by path too.
git worktree add -q -b claude/y "$wt/cy" >/dev/null 2>&1
(cd "$wt/cy" && echo d > d && git add d && git commit -qm d) >/dev/null 2>&1
out="$(scripts/worktree.sh remove "$wt/cy" 2>&1)"; rc=$?
check "W7 remove refuses an unpushed commit by path"   "$( [ "$rc" -eq 1 ] && [ -d "$wt/cy" ] && git show-ref --verify --quiet refs/heads/claude/y; echo $?)" "$out"

# W8: run from inside a worktree, the script still resolves the main repo: the
# main checkout carries the mark and the worktree it ran from does not. (A bare
# count of marks would pass vacuously if the worktree were mistaken for it.)
# The repo as git spells it (C:/Users/... long form on Git Bash); cygpath -m
# would give 8.3 short names for a mktemp dir.
repo_g="$(git -C "$tmp/repo" rev-parse --show-toplevel)"
mm() { local x="${1//\\//}"; echo "$x"; }   # backslashes to slashes
out="$(cd "$wt/w3" && bash scripts/worktree.sh list 2>&1)"
main_line="$(grep -F "$repo_g " <<<"$out" | head -1)"
w3_line="$(grep -F "repo-worktrees/w3" <<<"$out" | head -1)"
check "W8 from a worktree, the main checkout line carries the mark"   "$(has_s "$main_line" 'main checkout'; echo $?)" "$out"
check "W8 from a worktree, that worktree's own line does not"   "$([ -n "$w3_line" ] && ! has_s "$w3_line" 'main checkout' && ! has_s "$w3_line" NESTED; echo $?)" "$out"
out="$(cd "$wt/w3" && bash scripts/worktree.sh add w8probe 2>&1)"
check "W8 add from a worktree puts the new one beside the real repo"   "$([ -d "$wt/w8probe" ]; echo $?)" "$out"
git worktree remove "$wt/w8probe" >/dev/null 2>&1; git branch -D agent/w8probe >/dev/null 2>&1

# W9: a relative path is the caller's, not the repo's; a branch outside the
# workflow's prefixes is refused before anything is removed.
git worktree add -q -b claude/z "$wt/cz" >/dev/null 2>&1
out="$(cd "$wt" && bash "$tmp/repo/scripts/worktree.sh" remove ./cz 2>&1)"; rc=$?
check "W9 remove ./relative resolves against the caller's cwd"   "$( [ "$rc" -eq 0 ] && [ ! -e "$wt/cz" ] && ! git show-ref --verify --quiet refs/heads/claude/z; echo $?)" "$out"
git worktree add -q -b feature/q "$wt/fq" >/dev/null 2>&1
out="$(scripts/worktree.sh remove "$wt/fq" 2>&1)"; rc=$?
check "W9 a branch outside agent/claude/codex/worktree-* is refused"   "$( [ "$rc" -eq 1 ] && [ -d "$wt/fq" ] && git show-ref --verify --quiet refs/heads/feature/q; echo $?)" "$out"
git worktree remove --force "$wt/fq" >/dev/null 2>&1; git branch -D feature/q >/dev/null 2>&1

# W9b (S019.T050): a desktop-app worktree (.claude/worktrees/<slug>) is listed
# as expected, not NESTED or foreign, and `remove <slug>` finds it by name,
# still refusing when work would be lost.
git worktree add -q -b claude/calm-fox "$tmp/repo/.claude/worktrees/calm-fox" >/dev/null 2>&1
git worktree add -q -b claude/busy-owl "$tmp/repo/.claude/worktrees/busy-owl" >/dev/null 2>&1
(cd "$tmp/repo/.claude/worktrees/busy-owl" && echo o > o && git add o && git commit -qm o) >/dev/null 2>&1
out="$(scripts/worktree.sh list 2>&1)"
app_line="$(grep -F "worktrees/calm-fox" <<<"$out" | head -1)"
check "W9b list calls an app worktree expected, not NESTED or foreign"   "$(has_s "$app_line" 'app worktree' && ! has_s "$app_line" NESTED && ! has_s "$app_line" 'foreign prefix'; echo $?)" "$out"
out="$(scripts/worktree.sh remove calm-fox 2>&1)"; rc=$?
check "W9b remove <slug> removes a clean app worktree and its branch"   "$( [ "$rc" -eq 0 ] && [ ! -e "$tmp/repo/.claude/worktrees/calm-fox" ] && ! git show-ref --verify --quiet refs/heads/claude/calm-fox; echo $?)" "$out"
out="$(scripts/worktree.sh remove busy-owl 2>&1)"; rc=$?
check "W9b remove <slug> refuses an app worktree with an unlanded commit"   "$( [ "$rc" -eq 1 ] && [ -d "$tmp/repo/.claude/worktrees/busy-owl" ]; echo $?)" "$out"
git worktree remove --force "$tmp/repo/.claude/worktrees/busy-owl" >/dev/null 2>&1; git branch -D claude/busy-owl >/dev/null 2>&1

# W10: the hooks, fed JSON the way Claude Code does, through this host's python3.
slug=bold-oak-a3f2
so="$tmp/hook.stderr"
out="$(printf '{"name":"%s","cwd":"%s"}' "$slug" "$tmp/repo" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-create.sh 2>"$so")"; rc=$?
nl="$(printf '%s' "$out" | grep -c '')"
check "W10 create hook exits 0 and prints exactly one stdout line" "$([ "$rc" -eq 0 ] && [ "$nl" -eq 1 ]; echo $?)" "rc=$rc [$out] $(cat "$so")"
check "W10 that line is the sibling worktree path, no stray CR" "$([ "$(mm "$out")" = "$repo_g-worktrees/$slug" ] && [ "$(printf '%s' "$out" | tr -d '\r' | wc -c)" -eq "$(printf '%s' "$out" | wc -c)" ]; echo $?)" "[$out]"
check "W10 create hook made branch agent/$slug and said the gate was not probed"   "$(git show-ref --verify --quiet "refs/heads/agent/$slug" && [ -d "$wt/$slug" ] && has_s "$(cat "$so")" 'not probed'; echo $?)" "$(cat "$so")"
out="$(printf '{"name":"bad name"}' | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-create.sh 2>&1)"; rc=$?
check "W10 create hook refuses an invalid name" "$([ "$rc" -ne 0 ] && has_s "$out" invalid; echo $?)" "$out"
hp="$repo_g-worktrees/$slug"
out="$(printf '{"worktree_path":"%s"}' "$hp" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-remove.sh 2>&1)"; rc=$?
check "W10 remove hook removes it and its branch"   "$([ "$rc" -eq 0 ] && [ ! -e "$wt/$slug" ] && ! git show-ref --verify --quiet "refs/heads/agent/$slug"; echo $?)" "$out"
git worktree add -q -b claude/hk "$wt/hk" >/dev/null 2>&1
(cd "$wt/hk" && echo h > h && git add h && git commit -qm h) >/dev/null 2>&1
out="$(printf '{"worktree_path":"%s"}' "$repo_g-worktrees/hk" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-remove.sh 2>&1)"; rc=$?
check "W10 remove hook on an unpushed commit exits 0 and leaves the worktree"   "$([ "$rc" -eq 0 ] && [ -d "$wt/hk" ] && has_s "$out" REFUSING; echo $?)" "$out"

# W11 (S019.T008): a worktree starts at the HEAD of the checkout that asked
# for it. A session worktree one commit ahead of master spawns an isolated
# subagent; before, the hook ignored its cwd and the new worktree started at
# the main checkout's master, one commit behind.
git worktree add -q -b claude/ahead "$wt/ahead" >/dev/null 2>&1
(cd "$wt/ahead" && echo a > ahead.txt && git add ahead.txt && git commit -qm ahead) >/dev/null 2>&1
ahead="$(git -C "$wt/ahead" rev-parse HEAD)"; main_head="$(git rev-parse HEAD)"
out="$(printf '{"name":"w11a","cwd":"%s"}' "$wt/ahead" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-create.sh 2>&1)"; rc=$?
check "W11 create hook starts the worktree at the caller's HEAD, not master"   "$( [ "$rc" -eq 0 ] && [ "$(git -C "$wt/w11a" rev-parse HEAD 2>/dev/null)" = "$ahead" ]; echo $?)" "rc=$rc ahead=$ahead got=$(git -C "$wt/w11a" rev-parse HEAD 2>&1) $out"
mkdir -p "$tmp/elsewhere"
git init -q -b master "$tmp/other" && (cd "$tmp/other" && echo o > o && git add o && git commit -qm o) >/dev/null 2>&1
out="$(printf '{"name":"w11o","cwd":"%s"}' "$tmp/other" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-create.sh 2>&1)"; rc=$?
check "W11 a cwd in another repository starts at the main checkout's HEAD and says so"   "$( [ "$rc" -eq 0 ] && [ "$(git -C "$wt/w11o" rev-parse HEAD 2>/dev/null)" = "$main_head" ] && has_s "$out" 'another repository'; echo $?)" "rc=$rc $out"
out="$(printf '{"name":"w11b","cwd":"%s"}' "$tmp/elsewhere" | CLAUDE_PROJECT_DIR="$tmp/repo" bash configs/claude-code/hooks/worktree-create.sh 2>&1)"; rc=$?
check "W11 a cwd outside the repository falls back to the main checkout's HEAD"   "$( [ "$rc" -eq 0 ] && [ "$(git -C "$wt/w11b" rev-parse HEAD 2>/dev/null)" = "$main_head" ]; echo $?)" "rc=$rc $out"
out="$(scripts/worktree.sh add w11c --from "$ahead" 2>&1)"; rc=$?
check "W11 add --from <rev> starts a new branch at <rev>"   "$( [ "$rc" -eq 0 ] && [ "$(git -C "$wt/w11c" rev-parse HEAD 2>/dev/null)" = "$ahead" ]; echo $?)" "rc=$rc $out"
out="$(scripts/worktree.sh add w11d --from no-such-rev 2>&1)"; rc=$?
check "W11 add --from an unknown revision exits 2 and creates nothing"   "$( [ "$rc" -eq 2 ] && [ ! -e "$wt/w11d" ] && ! git show-ref --verify --quiet refs/heads/agent/w11d; echo $?)" "rc=$rc $out"
git worktree remove "$wt/w11c" >/dev/null 2>&1
out="$(scripts/worktree.sh add w11c --from "$main_head" 2>&1)"; rc=$?
check "W11 resuming a branch ignores --from and says so"   "$( [ "$rc" -eq 0 ] && has_s "$out" 'ignoring --from'; echo $?)" "rc=$rc $out"

# M (S020.T003): any project that uses project-workflow, not only ai-toolbox.
# A trunk named main, an origin/HEAD naming it, no tests/validate.sh.
git init -q --bare -b main "$tmp/m-origin.git"
git init -q -b main "$tmp/m"
( cd "$tmp/m" && mkdir scripts && cp "$script" scripts/worktree.sh && echo x > x && git add -A \
  && git commit -qm init && git remote add origin "$tmp/m-origin.git" && git push -q origin main \
  && git remote set-head origin main ) >/dev/null 2>&1
unset WORKTREE_SKIP_GATE
out="$(cd "$tmp/m" && bash scripts/worktree.sh add S012.T001 2>&1)"; rc=$?
check "M1 add works in a project whose trunk is main" \
  "$([ "$rc" -eq 0 ] && [ -d "$tmp/m-worktrees/S012.T001" ] && git -C "$tmp/m" show-ref --verify --quiet refs/heads/agent/S012.T001; echo $?)" "rc=$rc $out"
check "M1 the landing it prints rebases onto origin/main, and no gate is probed where none exists" \
  "$(has_s "$out" 'origin/main' && ! has_s "$out" 'origin/master' && has_s "$out" 'no gate'; echo $?)" "$out"
( cd "$tmp/m-worktrees/S012.T001" && echo y > y && git add y && git commit -qm y && git push -q origin HEAD:main ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh remove S012.T001 2>&1)"; rc=$?
check "M2 remove deletes a branch landed on origin/main" \
  "$([ "$rc" -eq 0 ] && ! git -C "$tmp/m" show-ref --verify --quiet refs/heads/agent/S012.T001 && has_s "$out" 'and branch agent/S012.T001'; echo $?)" "rc=$rc $out"
( cd "$tmp/m" && bash scripts/worktree.sh add m3 && cd "$tmp/m-worktrees/m3" && echo z > z && git add z && git commit -qm z ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh remove m3 2>&1)"; rc=$?
check "M3 remove still refuses a commit not on origin/main" \
  "$([ "$rc" -ne 0 ] && [ -d "$tmp/m-worktrees/m3" ] && has_s "$out" 'not yet on origin/main'; echo $?)" "rc=$rc $out"
# M6 (S020.T005): the gate a project declares is .ai-workflow.json's
# session.gate, the section ai_index.py also accepts; it is probed bare.
( cd "$tmp/m" && git fetch -q origin && git merge -q --ff-only origin/main \
  && printf '#!/bin/sh\nexit 0\n' > check.sh && chmod +x check.sh \
  && printf '{"session": {"gate": "check.sh"}}\n' > .ai-workflow.json && git add -A && git commit -qm gate \
  && git push -q origin main ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh add m6 2>&1)"; rc=$?
check "M6 add probes the declared session.gate" \
  "$([ "$rc" -eq 0 ] && has_s "$out" 'check.sh runs as a bare path'; echo $?)" "rc=$rc $out"
# M7 (S019.T038): session.gate as a list of commands, run in order with
# bash -c; the first failure is named.
( cd "$tmp/m" && printf '{"session": {"gate": ["true", "test -f x"]}}\n' > .ai-workflow.json \
  && git commit -qam gatelist && git push -q origin main ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh add m7 2>&1)"; rc=$?
check "M7 a session.gate list runs each command" "$([ "$rc" -eq 0 ] && has_s "$out" '2 command(s) from session.gate pass'; echo $?)" "rc=$rc $out"
( cd "$tmp/m" && printf '{"session": {"gate": ["true", "test -f nothere", "true"]}}\n' > .ai-workflow.json \
  && git commit -qam gatefail && git push -q origin main ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh add m7b 2>&1)"
check "M7 a failing command in the list is named" "$(has_s "$out" "command 2 'test -f nothere' DOES NOT PASS"; echo $?)" "$out"
# M8 (S019.T038): with no --from, a new branch starts at origin's trunk after
# a fetch, not at the main checkout's HEAD, which may be an old branch.
( cd "$tmp/m" && git checkout -q -b old-scaffold HEAD~3 ) >/dev/null 2>&1
( cd "$tmp/m-worktrees/m7" && echo n > n && git add n && git commit -qm n && git push -q origin HEAD:main ) >/dev/null 2>&1
tip="$(git -C "$tmp/m-origin.git" rev-parse main)"
out="$(cd "$tmp/m" && bash scripts/worktree.sh add S012.T008 2>&1)"; rc=$?
check "M8 add starts at origin's trunk after a fetch, not the stale HEAD" \
  "$([ "$rc" -eq 0 ] && [ "$(git -C "$tmp/m-worktrees/S012.T008" rev-parse HEAD 2>/dev/null)" = "$tip" ]; echo $?)" "rc=$rc tip=$tip got=$(git -C "$tmp/m-worktrees/S012.T008" rev-parse HEAD 2>&1) $out"
git -C "$tmp/m" remote set-url origin "$tmp/nowhere.git"
out="$(cd "$tmp/m" && bash scripts/worktree.sh add S012.T009 2>&1)"; rc=$?
check "M8 a failed fetch starts at the last-fetched origin trunk and says so" \
  "$([ "$rc" -eq 0 ] && [ "$(git -C "$tmp/m-worktrees/S012.T009" rev-parse HEAD 2>/dev/null)" = "$tip" ] && has_s "$out" 'fetch origin failed'; echo $?)" "rc=$rc $out"
git -C "$tmp/m" remote set-url origin "$tmp/m-origin.git"
# M9 (S019.T038): session.branch_tool makes agent/<tool>/<id>; a branch made
# before it was set is resumed under its old name.
( cd "$tmp/m" && git checkout -q main && git merge -q --ff-only origin/main \
  && printf '{"session": {"branch_tool": "claude"}}\n' > .ai-workflow.json ) >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh add S012.T010 2>&1)"; rc=$?
check "M9 session.branch_tool makes agent/claude/S012.T010" \
  "$([ "$rc" -eq 0 ] && git -C "$tmp/m" show-ref --verify --quiet refs/heads/agent/claude/S012.T010; echo $?)" "rc=$rc $out"
git -C "$tmp/m" worktree remove "$tmp/m-worktrees/S012.T008" >/dev/null 2>&1
out="$(cd "$tmp/m" && bash scripts/worktree.sh add S012.T008 2>&1)"; rc=$?
check "M9 an older agent/S012.T008 is resumed, not renamed" \
  "$([ "$rc" -eq 0 ] && has_s "$out" 'resuming existing branch agent/S012.T008' && ! git -C "$tmp/m" show-ref --verify --quiet refs/heads/agent/claude/S012.T008; echo $?)" "rc=$rc $out"
rm -f "$tmp/m/.ai-workflow.json"
export WORKTREE_SKIP_GATE=1

# M4: ai-toolbox's scripts/worktree.sh calls the skill's copy, from any folder
# of the checkout.
git init -q -b master "$tmp/tb"
( cd "$tmp/tb" && mkdir -p scripts skills/project-workflow/scripts && cp "$here/scripts/worktree.sh" scripts/ \
  && cp "$script" skills/project-workflow/scripts/worktree.sh && git add -A && git commit -qm init ) >/dev/null 2>&1
out="$(cd "$tmp/tb/skills" && bash ../scripts/worktree.sh add m4 2>&1)"; rc=$?
check "M4 scripts/worktree.sh hands over to the skill's copy, from a subfolder" \
  "$([ "$rc" -eq 0 ] && [ -d "$tmp/tb-worktrees/m4" ] && [ ! -e "$tmp/tb/skills-worktrees" ]; echo $?)" "rc=$rc $out"

# M5: the WorktreeCreate hook serves a project with no scripts/worktree.sh of
# its own, through the skill's copy beside the hook (here: $tmp/tb).
mkdir -p "$tmp/tb/configs/claude-code/hooks" && cp "$here"/configs/claude-code/hooks/*.sh "$tmp/tb/configs/claude-code/hooks/"
git init -q -b main "$tmp/n" && ( cd "$tmp/n" && echo n > n && git add n && git commit -qm n ) >/dev/null 2>&1
out="$(printf '{"name":"m5"}' | CLAUDE_PROJECT_DIR="$tmp/n" bash "$tmp/tb/configs/claude-code/hooks/worktree-create.sh" 2>/dev/null)"; rc=$?
check "M5 the create hook makes the sibling worktree with the skill's script" \
  "$([ "$rc" -eq 0 ] && [ -d "$tmp/n-worktrees/m5" ] && [ "$(mm "$out")" = "$(mm "$tmp/n-worktrees/m5")" ]; echo $?)" "rc=$rc [$out]"

if [ "$fails" -ne 0 ]; then
  echo "test-worktree.sh: $fails of $cases case(s) FAILED"; exit 1
fi
echo "test-worktree.sh: OK ($cases cases)"

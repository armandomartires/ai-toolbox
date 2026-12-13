#!/usr/bin/env bash
# Prove repo-home.sh (S020.T005, ADR-0074 in ai-toolbox): `path` derives a
# repository's home from its origin URL (https, ssh and scp forms, nested
# groups, a personal namespace), the same from a worktree; `clone` clones into
# the home and refuses an existing one; `audit` lists checkouts away from home,
# duplicates, stray worktrees and recorded exceptions, and moves nothing.
#
# Hermetic: mktemp folders, fake remote URLs never fetched, a local bare
# repository for clone. ai-toolbox's tests/validate.sh runs it.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RH="$HERE/repo-home.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GITLAB_URL
export REPO_HOME_BASES="$T/home/work:$T/win/work" REPO_HOME_WINUSER=someone
fails=0; cases=0
check() {  # check <name> <status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}
mkrepo() {  # mkrepo <dir> [origin-url]
  git init -q -b main "$1" && ( cd "$1" && echo x > x && git add x && git commit -qm init ) >/dev/null
  [ -n "${2:-}" ] && git -C "$1" remote add origin "$2"
  return 0
}

H="$T/home/work"
mkrepo "$T/a" "https://forge.example.invalid/sigmarecon/sysadmin/infrastructure.git"
out="$(bash "$RH" path "$T/a" 2>&1)"; rc=$?
check "P1 https, nested groups: the full path under the first base" \
  "$([ "$rc" -eq 0 ] && [ "$out" = "$H/sigmarecon/sysadmin/infrastructure" ]; echo $?)" "rc=$rc $out"
git -C "$T/a" worktree add -q -b agent/S001.T001 "$T/a-wt" >/dev/null 2>&1
out="$(cd "$T/a-wt" && bash "$RH" path 2>&1)"; rc=$?
check "P2 from a worktree, the same home (current folder by default)" \
  "$([ "$rc" -eq 0 ] && [ "$out" = "$H/sigmarecon/sysadmin/infrastructure" ]; echo $?)" "rc=$rc $out"
out="$(bash "$RH" path "$T/a" --windows 2>&1)"; rc=$?
check "P3 --windows prints the Windows form" \
  "$([ "$rc" -eq 0 ] && [ "$out" = 'C:\Users\someone\work\sigmarecon\sysadmin\infrastructure' ]; echo $?)" "rc=$rc $out"

for u in "git@forge.example.invalid:someone/ai-toolbox.git" \
         "ssh://git@forge.example.invalid:2222/someone/ai-toolbox.git" \
         "https://user:secret@forge.example.invalid:8443/someone/ai-toolbox"; do
  git -C "$T/a" remote set-url origin "$u"
  out="$(bash "$RH" path "$T/a" 2>&1)"; rc=$?
  check "P4 $(echo "$u" | cut -d: -f1) form, a personal namespace" \
    "$([ "$rc" -eq 0 ] && [ "$out" = "$H/someone/ai-toolbox" ]; echo $?)" "rc=$rc $out"
done
check "P4 a credential in the URL is never printed" "$(! bash "$RH" path "$T/a" 2>&1 | grep -q secret; echo $?)"

mkrepo "$T/none"
out="$(bash "$RH" path "$T/none" 2>&1)"; rc=$?
check "P5 no origin: exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == *origin* ]]; echo $?)" "rc=$rc $out"
git -C "$T/none" remote add origin "$T/some/local.git"
out="$(bash "$RH" path "$T/none" 2>&1)"; rc=$?
check "P5 an origin that is a local path has no home: exit 1" "$([ "$rc" -eq 1 ]; echo $?)" "rc=$rc $out"

# clone: from $GITLAB_URL, into the home
git init -q --bare -b main "$T/forge/grp/sub/proj.git"
mkrepo "$T/seed" && git -C "$T/seed" push -q "$T/forge/grp/sub/proj.git" main 2>/dev/null
out="$(bash "$RH" clone grp/sub/proj 2>&1)"; rc=$?
check "C1 clone without \$GITLAB_URL is refused (exit 2)" "$([ "$rc" -eq 2 ] && [[ "$out" == *GITLAB_URL* ]]; echo $?)" "rc=$rc $out"
out="$(GITLAB_URL="file://$T/forge" bash "$RH" clone grp/sub/proj 2>&1)"; rc=$?
check "C2 clone puts it at its home" \
  "$([ "$rc" -eq 0 ] && [ -f "$H/grp/sub/proj/x" ]; echo $?)" "rc=$rc $out"
out="$(GITLAB_URL="file://$T/forge" bash "$RH" clone grp/sub/proj 2>&1)"; rc=$?
check "C3 a second clone into an existing home is refused (exit 1)" "$([ "$rc" -eq 1 ] && [[ "$out" == *exists* ]]; echo $?)" "rc=$rc $out"
out="$(GITLAB_URL="file://$T/forge" bash "$RH" clone ../escape 2>&1)"; rc=$?
check "C4 a path with .. is refused (exit 2)" "$([ "$rc" -eq 2 ] && [ ! -e "$T/home/escape" ]; echo $?)" "rc=$rc $out"

# audit
R="$T/roots"; mkdir -p "$R/work" "$R/ai-work" "$T/win/work"
U=https://forge.example.invalid
mkrepo "$H/grp/ok" "$U/grp/ok.git"                       # at home
mkrepo "$R/ai-work/misplaced" "$U/grp/misplaced.git"     # away
mkrepo "$H/grp/twice" "$U/grp/twice.git"                 # at home ...
mkrepo "$T/win/work/grp/twice" "$U/grp/twice.git"        # ... and at its Windows home: a duplicate
mkrepo "$H/grp/ok-moved" "$U/grp/ok.git"                 # a second ok: duplicate and away
git -C "$H/grp/ok" worktree add -q -b agent/S002.T001 "$H/grp/ok-worktrees/S002.T001" >/dev/null 2>&1
git -C "$H/grp/ok" worktree add -q -b agent/x "$R/work/stray-wt" >/dev/null 2>&1
mkrepo "$R/work/excepted" "$U/someone/excepted.git"
printf '{"session": {"home_exception": "S019.T035: moves once"}}\n' > "$R/work/excepted/.ai-workflow.json"
mkrepo "$R/work/noorigin"
before="$(find "$T" -path '*/.git' -prune -o -print | sort | md5sum)"
out="$(bash "$RH" audit "$H" "$R/work" "$R/ai-work" "$T/win/work" 2>&1)"; rc=$?
after="$(find "$T" -path '*/.git' -prune -o -print | sort | md5sum)"
check "A1 audit exits 1 when something is listed" "$([ "$rc" -eq 1 ]; echo $?)" "rc=$rc $out"
check "A2 a misplaced clone: current → home" \
  "$(grep -q "^away .*$R/ai-work/misplaced → $H/grp/misplaced$" <<<"$out"; echo $?)" "$out"
check "A3 a duplicate across the two systems is listed once, with both paths" \
  "$([ "$(grep -c '^duplicate grp/twice' <<<"$out")" -eq 1 ] && grep '^duplicate grp/twice' <<<"$out" | grep -q "$T/win/work/grp/twice"; echo $?)" "$out"
check "A3 a second clone of grp/ok is a duplicate and away" \
  "$(grep -q '^duplicate grp/ok:' <<<"$out" && grep -q "^away .*$H/grp/ok-moved" <<<"$out"; echo $?)" "$out"
check "A4 at home, and its worktree beside it, are not listed" \
  "$(! grep -qE "^(away|worktree) +$H/grp/(ok|ok-worktrees/S002.T001)( |$)" <<<"$out"; echo $?)" "$out"
check "A5 a worktree away from <home>-worktrees/ is marked" \
  "$(grep -q "^worktree .*$R/work/stray-wt" <<<"$out"; echo $?)" "$out"
check "A6 a recorded exception is shown, not counted as away" \
  "$(grep -q "^exception .*$R/work/excepted.*S019.T035" <<<"$out" && ! grep -q "^away .*excepted" <<<"$out"; echo $?)" "$out"
check "A7 a checkout with no origin is noted" "$(grep -q "^no-origin .*$R/work/noorigin" <<<"$out"; echo $?)" "$out"
check "A8 audit moved, made and deleted nothing" "$([ "$before" = "$after" ]; echo $?)"
out="$(bash "$RH" audit "$H/grp/ok" 2>&1)"; rc=$?
check "A9 a clean root exits 0" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
out="$(bash "$RH" audit "$T/no-such-root" 2>&1)"; rc=$?
check "A9 a missing root is a usage error (exit 2)" "$([ "$rc" -eq 2 ]; echo $?)" "rc=$rc $out"

echo "check-repo-home.sh: $cases cases, $fails failed"
[ "$fails" -eq 0 ]

#!/usr/bin/env bash
# Prove handover.sh (S020.T004, ADR-0073 clause 4): `write` puts the task
# report in <root>/sessions/<task-id>.md in the session schema's shape and
# rewrites it, refuses a report that is not the five lines, takes the task from
# an agent/S###.T### branch; `read` prints a task's handover or the newest one;
# `check` says when it is missing or older than the branch's last commit.
#
# Hermetic: a mktemp repository, local git only. ai-toolbox's tests/validate.sh
# runs it. WHAT IT DOES NOT PROVE: that a report says anything true.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HO="$HERE/handover.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
fails=0; cases=0
check() {  # check <name> <status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}

report() {  # report <result>
  printf 'Result:   %s\nChanged:  a.py — one thing\n          b.md — another\nVerified: make test → 3 passed\nPushed:   not pushed — fixture\nNext:     the next step\n' "$1"
}

R="$T/p"; git init -q -b main "$R"; mkdir -p "$R/.ai"
( cd "$R" && echo x > x && git add -A && git commit -qm init )
F="$R/.ai/sessions/S012.T001.md"

out="$(cd "$R" && report "done — first" | bash "$HO" write --task S012.T001 --agent "model-x (Harness)" 2>&1)"; rc=$?
check "H1 write puts the handover at .ai/sessions/<task-id>.md" "$([ "$rc" -eq 0 ] && [ -f "$F" ]; echo $?)" "rc=$rc $out"
check "H1 it is the session schema's shape" "$(bash "$HERE/check-artifact.sh" "$F" --kind session >/dev/null 2>&1; echo $?)" "$(bash "$HERE/check-artifact.sh" "$F" --kind session 2>&1)"
check "H1 it holds the five lines, the agent and no FILL marker" \
  "$(grep -q '^Result:   done — first$' "$F" && grep -q '^          b.md — another$' "$F" && grep -q '^Next:     the next step$' "$F" \
     && grep -q 'model-x (Harness)' "$F" && ! grep -q 'FILL' "$F"; echo $?)" "$(cat "$F")"

out="$(cd "$R" && bash "$HO" read --task S012.T001 2>&1)"; rc=$?
check "H2 read --task prints it" "$([ "$rc" -eq 0 ] && [[ "$out" == *"Result:   done — first"* ]]; echo $?)" "rc=$rc $out"

( cd "$R" && report "partial — second" | bash "$HO" write --task S012.T001 >/dev/null 2>&1 )
check "H3 a second write rewrites the file: one report, the latest" \
  "$([ "$(grep -c '^Result:' "$F")" -eq 1 ] && grep -q 'partial — second' "$F"; echo $?)" "$(cat "$F")"

before="$(cat "$F")"
out="$(cd "$R" && printf 'Result:   done\nChanged:  x\nVerified: y\nNext:     z\n' | bash "$HO" write --task S012.T001 2>&1)"; rc=$?
check "H4 a report without its Pushed line is refused (exit 2), the file untouched" \
  "$([ "$rc" -eq 2 ] && [ "$(cat "$F")" = "$before" ] && [[ "$out" == *Pushed* ]]; echo $?)" "rc=$rc $out"
out="$(cd "$R" && report "done" | bash "$HO" write --task S12.T1 2>&1)"; rc=$?
check "H4 a task id that is not S###.T### is refused" "$([ "$rc" -eq 2 ]; echo $?)" "rc=$rc $out"

out="$(cd "$R" && report "done — no task" | bash "$HO" write 2>&1)"; rc=$?
check "H5 with no --task, off an agent/ branch, write is refused" "$([ "$rc" -eq 2 ] && [[ "$out" == *--task* ]]; echo $?)" "rc=$rc $out"
( cd "$R" && git add -A && git commit -qm h1 && git checkout -qb agent/S012.T002 )
out="$(cd "$R" && report "done — from the branch" | bash "$HO" write 2>&1)"; rc=$?
check "H5 on agent/S012.T002 the task comes from the branch" \
  "$([ "$rc" -eq 0 ] && grep -q 'from the branch' "$R/.ai/sessions/S012.T002.md" && grep -q 'agent/S012.T002' "$R/.ai/sessions/S012.T002.md"; echo $?)" "rc=$rc $out"
( cd "$R" && git checkout -qb agent/claude/S012.T003 )
out="$(cd "$R" && report "done — tool form" | bash "$HO" write 2>&1)"; rc=$?
check "H5 on agent/claude/S012.T003 the task comes from the branch's last segment (S019.T038)" \
  "$([ "$rc" -eq 0 ] && grep -q 'tool form' "$R/.ai/sessions/S012.T003.md"; echo $?)" "rc=$rc $out"
rm -f "$R/.ai/sessions/S012.T003.md"; ( cd "$R" && git checkout -q agent/S012.T002 )

out="$(cd "$R" && bash "$HO" check 2>&1)"; rc=$?
check "H6 check: written, not yet committed, is current" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
( cd "$R" && git add -A && git commit -qm "task and handover" )
out="$(cd "$R" && bash "$HO" check 2>&1)"; rc=$?
check "H6 check: committed in the branch's last commit, current" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
( cd "$R" && echo more > more && git add -A && git commit -qm "later work" )
out="$(cd "$R" && bash "$HO" check 2>&1)"; rc=$?
check "H6 check: a commit after it makes it stale (exit 1)" "$([ "$rc" -eq 1 ] && [[ "$out" == *stale* ]]; echo $?)" "rc=$rc $out"
out="$(cd "$R" && bash "$HO" check --task S012.T009 2>&1)"; rc=$?
check "H6 check: a missing handover is exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == *missing* ]]; echo $?)" "rc=$rc $out"

( cd "$R" && git checkout -q main )
out="$(cd "$R" && bash "$HO" read 2>&1)"; rc=$?
check "H7 read with no task prints the newest committed handover" "$([ "$rc" -eq 0 ] && [[ "$out" == *"partial — second"* ]]; echo $?)" "rc=$rc $out"
out="$(cd "$R" && bash "$HO" read --task S012.T009 2>&1)"; rc=$?
check "H7 read of a task with none is exit 1" "$([ "$rc" -eq 1 ]; echo $?)" "rc=$rc $out"

L="$T/l"; git init -q -b main "$L"; mkdir -p "$L/plan"
printf '{"root": "plan/", "entrypoint": "00.CONVENTIONS.md"}\n' > "$L/.ai-layout.json"
out="$(cd "$L" && report "done" | bash "$HO" write --task S001.T001 2>&1)"; rc=$?
check "H8 the root comes from .ai-layout.json" "$([ "$rc" -eq 0 ] && [ -f "$L/plan/sessions/S001.T001.md" ] && [ ! -e "$L/.ai" ]; echo $?)" "rc=$rc $out"

echo "check-handover.sh: $cases cases, $fails failed"
[ "$fails" -eq 0 ]

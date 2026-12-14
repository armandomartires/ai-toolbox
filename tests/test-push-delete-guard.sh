#!/usr/bin/env bash
# test-push-delete-guard.sh — the push-delete guard's decisions (S019.T037).
#
# Feeds configs/claude-code/hooks/push-delete-guard.sh the PreToolUse input
# Claude Code sends for a Bash call, and checks deny or no decision. Hermetic:
# no git runs, nothing is pushed. WHAT IT DOES NOT PROVE: that Claude Code runs
# the hook (install.sh merges it; test-install.sh Q1 checks the merge).
set -u
cd "$(dirname "$0")/.." || exit 1
HOOK=configs/claude-code/hooks/push-delete-guard.sh
pass=0 fail=0

decision() {
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$1" \
    | bash "$HOOK"
}

expect() {   # expect deny|none "<command>"
  local want="$1" cmd="$2" out got
  out=$(decision "$cmd")
  case "$out" in *'"permissionDecision": "deny"'*) got=deny ;; '') got=none ;; *) got="other: $out" ;; esac
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); echo "PASS $want: $cmd"
  else fail=$((fail + 1)); echo "FAIL want $want, got $got: $cmd"; fi
}

expect deny 'git push origin :feature'
expect deny 'git push origin +:feature'
expect deny 'git -C . push origin :a'
expect deny 'git -c push.default=current push origin :old'
expect deny 'cd sub && git push origin :gone'
expect deny 'git push origin main :old-branch'
expect deny 'vgit_origin push origin :stale'
expect deny 'GIT_TRACE=1 git push --no-verify github :x'
expect deny "git fetch origin; git push origin ':quoted'"
expect none 'git push origin HEAD:master'
expect none 'git push origin master'
expect none 'git push origin :'
expect none 'git push origin refs/heads/a:refs/heads/b'
expect none 'echo "git push origin :x"'
expect none 'git log --oneline :x'
expect none 'ls -la'
expect none "git push origin ':unbalanced"
# Malformed input gives no decision rather than a crash.
out=$(printf 'not json' | bash "$HOOK"); rc=$?
if [ "$rc" -eq 0 ] && [ -z "$out" ]; then pass=$((pass + 1)); echo "PASS none: malformed input"
else fail=$((fail + 1)); echo "FAIL malformed input: rc=$rc out=$out"; fi

echo "test-push-delete-guard: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

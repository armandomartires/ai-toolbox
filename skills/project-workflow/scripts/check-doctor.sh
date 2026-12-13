#!/usr/bin/env bash
# Prove doctor.sh (S020.T006, ADR-0073 clause 5 in ai-toolbox): it stops
# (exit 2) only below the repository root or with the repository away from its
# home, honours a recorded home exception, warns (exit 1) on the rest, is clean
# (exit 0) in a task's worktree beside a repository at home, creates no Vault
# token at start (`reach` only; `check` with --full), and never prints a secret.
#
# Hermetic: mktemp repositories, fake remote URLs, a stub vault_secrets.py
# that records its calls. ai-toolbox's tests/validate.sh runs it.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DR="$HERE/doctor.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
SECRET="s.PLANTED-doctor-secret-7f3a"
export HOME="$T/h" REPO_HOME_BASES="$T/work" VAULT_TOKEN="$SECRET" VAULT_ADDR="https://vault.example.invalid:8200"
mkdir -p "$HOME" && printf '%s' "$SECRET" > "$HOME/.vault-token"
CALLS="$T/vault-calls"
cat > "$T/vault_secrets.py" <<EOF
import sys
open("$CALLS", "a").write(" ".join(sys.argv[1:]) + "\n")
if sys.argv[1:2] == ["reach"]:
    print("vault: stub " + ("unreachable" if "$T" and __import__("os").path.exists("$T/vault-down") else "reachable"))
    sys.exit(1 if __import__("os").path.exists("$T/vault-down") else 0)
print("check: names only")
EOF
export DOCTOR_VAULT_SECRETS="$T/vault_secrets.py"
fails=0; cases=0; ALL=""
check() {  # check <name> <status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}
doc() { out="$(cd "$1" && shift && bash "$DR" "$@" 2>&1)"; rc=$?; ALL="$ALL$out"; }

M="$T/work/grp/proj"
git init -q -b main "$M" && ( cd "$M" && echo x > x && git add x && git commit -qm init ) >/dev/null
git -C "$M" remote add origin "https://forge.example.invalid/grp/proj.git"
git -C "$M" worktree add -q -b agent/S001.T001 "$M-worktrees/S001.T001" >/dev/null 2>&1
W="$M-worktrees/S001.T001"

doc "$W"
check "D1 a task's worktree beside a repository at home: exit 0" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
doc "$W" --quiet
check "D1 --quiet prints nothing when clean" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)" "rc=$rc [$out]"
mkdir -p "$W/sub"
doc "$W/sub"
check "D2 below the root: exit 2, STOP, fix by the agent" \
  "$([ "$rc" -eq 2 ] && grep -q '^STOP .*FIX (agent)' <<<"$out"; echo $?)" "rc=$rc $out"

A="$T/elsewhere/proj"
git clone -q "$M" "$A" 2>/dev/null && git -C "$A" remote set-url origin "https://forge.example.invalid/grp/proj.git"
git -C "$A" checkout -qb agent/S001.T002
doc "$A"
check "D3 the repository away from its home: exit 2, the home named, fix by the owner" \
  "$([ "$rc" -eq 2 ] && grep -q "^STOP .*$M.*FIX (owner)" <<<"$out"; echo $?)" "rc=$rc $out"
printf '{"session": {"home_exception": "S009.T001: moves later"}}\n' > "$A/.ai-workflow.json"
doc "$A"
check "D4 a recorded home exception is honoured: no stop" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
mv "$A/.ai-workflow.json" "$T/exc.json"
git -C "$A" worktree add -q -b agent/S001.T009 "$A-worktrees/S001.T009" >/dev/null 2>&1
cp "$T/exc.json" "$A-worktrees/S001.T009/.ai-workflow.json"
doc "$A-worktrees/S001.T009"
check "D4 the exception in the session's tree counts when the main checkout lags" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"

doc "$M"
check "D5 the main checkout on its trunk: a warning (exit 1), worktree.sh named" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN .*worktree.sh add' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" worktree add -q -b claude/bold-oak "$M/.claude/worktrees/bold-oak" >/dev/null 2>&1
doc "$M/.claude/worktrees/bold-oak"
check "D6 an app-made worktree on claude/*: a warning, not a stop" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN .*app-made' <<<"$out"; echo $?)" "rc=$rc $out"

printf '{"session": {"bogus": 1}}\n' > "$W/.ai-workflow.json"
doc "$W"
check "D7 an .ai-workflow.json ai_index.py refuses: a warning naming it" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN .*ai-workflow.json' <<<"$out"; echo $?)" "rc=$rc $out"
rm "$W/.ai-workflow.json"
echo 'tracker = bogus' > "$W/tracker.conf"
doc "$W"
check "D8 tracker.sh check failing: a warning" "$([ "$rc" -eq 1 ] && grep -q '^WARN .*tracker' <<<"$out"; echo $?)" "rc=$rc $out"
rm "$W/tracker.conf"

printf 'backend = vault\nproject = proj\n' > "$W/secrets.conf"
: > "$CALLS"; doc "$W"
check "D9 secrets.conf on the vault backend: the start check runs reach only (no token)" \
  "$([ "$rc" -eq 0 ] && [ "$(cat "$CALLS")" = "reach" ]; echo $?)" "rc=$rc calls=[$(cat "$CALLS")] $out"
touch "$T/vault-down"; : > "$CALLS"; doc "$W"
check "D9 Vault unreachable: a warning with reach's line, fix by the owner" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN .*stub unreachable.*FIX (owner)' <<<"$out"; echo $?)" "rc=$rc $out"
rm "$T/vault-down"
: > "$CALLS"; doc "$W" --full
check "D10 --full adds the full check" "$([ "$rc" -eq 0 ] && grep -qx 'check' "$CALLS" && grep -qx 'reach' "$CALLS"; echo $?)" "calls=[$(cat "$CALLS")] $out"
printf 'backend = local\nproject = proj\n' > "$W/secrets.conf"
: > "$CALLS"; doc "$W"
check "D11 a non-vault backend never calls Vault" "$([ "$rc" -eq 0 ] && [ ! -s "$CALLS" ]; echo $?)" "calls=[$(cat "$CALLS")]"
rm "$W/secrets.conf"

N="$T/work/grp/noorigin"; git init -q -b main "$N" && git -C "$N" checkout -qb agent/S001.T003
doc "$N"
check "D12 no origin: a warning, not a stop" "$([ "$rc" -eq 1 ] && grep -q '^WARN .*origin' <<<"$out"; echo $?)" "rc=$rc $out"
doc "$W" --bogus
check "D13 a usage error is exit 64" "$([ "$rc" -eq 64 ]; echo $?)" "rc=$rc $out"
doc "$T"
check "D13 outside any repository: exit 2" "$([ "$rc" -eq 2 ]; echo $?)" "rc=$rc $out"

check "D14 no output of any case contains the planted secret" "$( ! grep -qF "$SECRET" <<<"$ALL"; echo $?)"

echo "check-doctor.sh: $cases cases, $fails failed"
[ "$fails" -eq 0 ]

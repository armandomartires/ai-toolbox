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
git -C "$A" checkout -q main
doc "$A"
check "D4 a recorded home exception is honoured: no stop" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
mv "$A/.ai-workflow.json" "$T/exc.json"
git -C "$A" worktree add -q -b agent/S001.T009 "$A-worktrees/S001.T009" >/dev/null 2>&1
cp "$T/exc.json" "$A-worktrees/S001.T009/.ai-workflow.json"
doc "$A-worktrees/S001.T009"
check "D4 the exception in the session's tree counts when the main checkout lags" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"

doc "$M"
check "D5 a clean main checkout on its trunk: a note naming worktree.sh, exit 0 (S019.T038)" \
  "$([ "$rc" -eq 0 ] && grep -q '^note worktree: the main checkout.*worktree.sh add' <<<"$out" && ! grep -q '^WARN' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" checkout -qb agent/claude/scaffold
doc "$M"
check "D15 the main checkout off its trunk: a warning naming both, the switch for the owner" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN main checkout: on agent/claude/scaffold, not main.*FIX (owner): git -C .* switch main' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" checkout -q main
( cd "$M" && git checkout -qb ahead && echo y > y && git add y && git commit -qm y \
  && git update-ref refs/remotes/origin/main HEAD && git checkout -q main && git branch -qD ahead ) >/dev/null 2>&1
doc "$M"
check "D16 the main checkout behind the last-fetched origin trunk: a warning with the count" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN main checkout: main is 1 commit(s) behind the last-fetched origin/main' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" merge -q --ff-only origin/main
doc "$M"
check "D16 up to date again: the note says so, exit 0" "$([ "$rc" -eq 0 ] && grep -q 'up to date with the last fetch' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" worktree add -q -b claude/bold-oak "$M/.claude/worktrees/bold-oak" >/dev/null 2>&1
doc "$M/.claude/worktrees/bold-oak"
check "D6 an app-made worktree on claude/*: a note with the instruction, exit 0 (S019.T038)" \
  "$([ "$rc" -eq 0 ] && grep -q '^note worktree: .*app-made.*worktree.sh add.*never edit this one; archiving the session leaves it, worktree.sh remove <slug>' <<<"$out"; echo $?)" "rc=$rc $out"
git -C "$M" worktree add -q -b agent/claude/S001.T005 "$M-worktrees/S001.T005" >/dev/null 2>&1
doc "$M-worktrees/S001.T005"
check "D17 a task worktree on agent/<tool>/S###.T###: exit 0" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
mkdir -p "$HOME/.claude/plugins/synced/org1/oldpw/skills/project-workflow"
printf -- '---\nname: project-workflow\nmetadata:\n  version: "2.1.0"\n---\n' > "$HOME/.claude/plugins/synced/org1/oldpw/skills/project-workflow/SKILL.md"
doc "$W"
check "D18 a synced plugin copy at another version: a warning naming it, fix by the owner" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN copies: .*2.1.0 at ~/.claude/plugins/synced/org1/oldpw/skills/project-workflow.*FIX (owner)' <<<"$out"; echo $?)" "rc=$rc $out"
# Synced but only "available": downloaded, never loaded (S019.T041).
printf '{"server_plugin_id":"p1","marketplace_name":"My Uploads","installation_preference":"available","marketplace_kind":"account_uploads"}' > "$HOME/.claude/plugins/synced/org1/oldpw.meta.json"
doc "$W"
check "D19 a synced copy only available to install: no copies warning, exit 0" \
  "$([ "$rc" -eq 0 ] && ! grep -q '^WARN copies' <<<"$out"; echo $?)" "rc=$rc $out"
printf '{"server_plugin_id":"p1","marketplace_name":"Organization library","installation_preference":"auto_install","marketplace_kind":"org_library"}' > "$HOME/.claude/plugins/synced/org1/oldpw.meta.json"
doc "$W"
check "D19 a synced copy installed automatically: still a copies warning" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN copies: .*2.1.0 at ~/.claude/plugins/synced/org1/oldpw' <<<"$out"; echo $?)" "rc=$rc $out"
rm -rf "$HOME/.claude"
# A copy vendored in this repository is the agent's to re-vendor, not the
# owner's (S019.T050); the skill's own source tree is neither.
mkdir -p "$W/tools/project-workflow"
printf -- '---\nname: project-workflow\nmetadata:\n  version: "9.0.0"\n---\n' > "$W/tools/project-workflow/SKILL.md"
git -C "$W" add tools && git -C "$W" commit -qm vendored
doc "$W"
check "D20 a vendored copy at another version: a vendored warning, fix by the agent, no copies warning" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN vendored: .*9.0.0 at tools/project-workflow.*FIX (agent): in this task.*vendor-skill.sh' <<<"$out" && ! grep -q '^WARN copies' <<<"$out"; echo $?)" "rc=$rc $out"
# The same with the repository under $HOME, as on a real host (S019.T051).
HOME="$T/work" doc "$W"
check "D20b under \$HOME: the vendored copy is still named by its repository path" \
  "$([ "$rc" -eq 1 ] && grep -q '^WARN vendored: .*9.0.0 at tools/project-workflow\. ' <<<"$out"; echo $?)" "rc=$rc $out"
mkdir -p "$W/skills" && git -C "$W" mv tools/project-workflow skills/project-workflow
git -C "$W" commit -qm source
doc "$W"
check "D20 the skill's own source (skills/project-workflow, no VENDORED.md): no warning" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
HOME="$T/work" doc "$W"
check "D20b under \$HOME: the skill's own source is still no warning" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"
git -C "$W" rm -rq skills && git -C "$W" commit -qm unvendor

# An adopted project (a templates lock) behind the running release gets one
# warning naming the command that catches up (S019.T050).
mkdir -p "$W/.ai"
bash "$HERE/update-templates.sh" --into "$W" --write >/dev/null 2>&1
doc "$W"
check "D21 templates current with the release: no templates warning" \
  "$([ "$rc" -eq 0 ] && ! grep -q '^WARN templates' <<<"$out"; echo $?)" "rc=$rc $out"
echo "an earlier release" > "$W/.ai/reference/tracker.md"
h=$(sha256sum "$W/.ai/reference/tracker.md" | cut -d' ' -f1)
sed -i "s|^[0-9a-f]*  reference/tracker.md\$|$h  reference/tracker.md|" "$W/.ai/.templates.lock"
doc "$W"
check "D21 templates behind the release: one warning with the catch-up command and the CHANGELOG" \
  "$([ "$rc" -eq 1 ] && [ "$(grep -c '^WARN templates' <<<"$out")" -eq 1 ] && grep -q '^WARN templates: behind .*FIX (agent): in a task, .*update-templates.sh --into . --write .*CHANGELOG.md' <<<"$out"; echo $?)" "rc=$rc $out"
rm -rf "$W/.ai"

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

#!/usr/bin/env bash
# Prove the Claude Code session adapter (S020.T007, ADR-0073 clause 6) as the
# ai-toolbox-skills plugin ships it: each command in the plugin's
# hooks/hooks.json, ${CLAUDE_PLUGIN_ROOT} expanded, fed a recorded hook input.
#   SessionStart prints doctor.sh's lines and the handover, leads with a stop
#   instruction when doctor exits 2, and is silent outside a project.
#   SessionEnd notes a missing handover on stderr and never fails.
#   PreToolUse on a git push runs doctor.sh --full once per session, and never
#   denies or asks.
# Hermetic: mktemp repositories, a stub vault_secrets.py. tests/validate.sh
# runs it. WHAT IT DOES NOT PROVE: that Claude Code runs the hooks as
# documented; the live check in S020.T007's brief does.
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
PLUGIN="${1:-$here/plugins/ai-toolbox-skills}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE CLAUDE_PROJECT_DIR
export HOME="$T/h" REPO_HOME_BASES="$T/work" VAULT_ADDR="https://vault.example.invalid:8200"
mkdir -p "$HOME"
CALLS="$T/vault-calls"
printf 'import sys\nopen("%s", "a").write(" ".join(sys.argv[1:]) + "\\n")\nprint("vault: stub reachable")\n' "$CALLS" > "$T/vault_secrets.py"
export DOCTOR_VAULT_SECRETS="$T/vault_secrets.py"
fails=0; cases=0
check() {
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}

# The command each event runs, from the built plugin.
cmd_for() {  # cmd_for <event>
  python3 - "$PLUGIN/hooks/hooks.json" "$1" "$PLUGIN" <<'PY' 2>/dev/null
import json, sys
path, event, root = sys.argv[1:4]
for entry in json.load(open(path))["hooks"].get(event, []):
    for h in entry.get("hooks", []):
        print(h["command"].replace("${CLAUDE_PLUGIN_ROOT}", root)); sys.exit(0)
sys.exit(1)
PY
}
run() {  # run <event> <json>: sets out, err, rc
  local c; c="$(cmd_for "$1")" || { out=""; err="no $1 hook in $PLUGIN/hooks/hooks.json"; rc=127; return; }
  out="$(printf '%s' "$2" | bash -c "$c" 2>"$T/err")"; rc=$?; err="$(cat "$T/err")"
}

check "C0 hooks.json declares SessionStart, SessionEnd and a Bash PreToolUse" \
  "$(python3 - "$PLUGIN/hooks/hooks.json" <<'PY' >/dev/null 2>&1; echo $?
import json, sys
h = json.load(open(sys.argv[1]))["hooks"]
assert h["SessionStart"] and h["SessionEnd"]
assert any(e.get("matcher") == "Bash" for e in h["PreToolUse"])
for ev in h.values():
    for e in ev:
        for x in e["hooks"]:
            assert 0 < x["timeout"] <= 60, x
PY
)"

M="$T/work/grp/proj"
git init -q -b main "$M" && ( cd "$M" && mkdir -p .ai/sessions && touch .ai/sessions/.gitkeep && echo x > x && touch secrets.map && git add -A && git commit -qm init ) >/dev/null
git -C "$M" remote add origin "https://forge.example.invalid/grp/proj.git"
git -C "$M" worktree add -q -b agent/S001.T001 "$M-worktrees/S001.T001" >/dev/null 2>&1
W="$M-worktrees/S001.T001"
printf 'Result:   partial — fixture\nChanged:  x — y\nVerified: z → ok\nPushed:   not pushed — fixture\nNext:     the planted next step\n' \
  | ( cd "$W" && bash "$PLUGIN/skills/project-workflow/scripts/handover.sh" write >/dev/null 2>&1 )
( cd "$W" && git add -A && git commit -qm handover ) >/dev/null
J() { printf '{"session_id":"%s","cwd":"%s","hook_event_name":"%s","source":"startup"}' "$1" "$2" "$3"; }

run SessionStart "$(J s1 "$W" SessionStart)"
check "S1 a clean start: exit 0, doctor ok, the handover's Next line" \
  "$([ "$rc" -eq 0 ] && [[ "$out" == *"doctor.sh: ok"* ]] && [[ "$out" == *"the planted next step"* ]]; echo $?)" "rc=$rc $out $err"
check "S1 no stop instruction when doctor is clean" "$([[ "$out" != *"must not go on"* ]]; echo $?)" "$out"
mkdir -p "$W/sub"
run SessionStart "$(J s1 "$W/sub" SessionStart)"
check "S2 a start below the root leads with the stop instruction" \
  "$([ "$rc" -eq 0 ] && [[ "$(printf '%s' "$out" | head -1)" == *"must not go on"* ]] && [[ "$out" == *"STOP root"* ]]; echo $?)" "rc=$rc $out"
git init -q -b main "$T/plain" && ( cd "$T/plain" && echo x > x && git add x && git commit -qm i ) >/dev/null
run SessionStart "$(J s1 "$T/plain" SessionStart)"
check "S3 a repository with no .ai/ layer: silent, exit 0" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)" "rc=$rc [$out]"
run SessionStart "$(J s1 "$T" SessionStart)"
check "S3 outside any repository: silent, exit 0" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)" "rc=$rc [$out]"
# The first line names the rules file only where it exists (S019.T039).
first() { printf '%s' "$out" | grep -m1 '^Session start check'; }
run SessionStart "$(J s1 "$W" SessionStart)"
check "S4 not adopted: the first line names no missing rules file, and the playbook" \
  "$([[ "$(first)" == *"not adopted here"* ]] && [[ "$(first)" == *"adopt-session-model.md"* ]] && [[ "$(first)" != *"; .ai/reference/session-rules.md):"* ]]; echo $?)" "$(first)"
mkdir -p "$W/.ai/reference" && echo rules > "$W/.ai/reference/session-rules.md"
run SessionStart "$(J s1 "$W" SessionStart)"
check "S4 adopted: the first line names .ai/reference/session-rules.md" \
  "$([[ "$(first)" == *"; .ai/reference/session-rules.md):" ]]; echo $?)" "$(first)"
rm -rf "$W/.ai/reference"
L="$T/work/grp/laid"
git init -q -b main "$L" && ( cd "$L" && mkdir -p gov/reference && echo rules > gov/reference/session-rules.md && printf '{"root": "gov/"}\n' > .ai-layout.json && echo x > x && git add -A && git commit -qm i ) >/dev/null
run SessionStart "$(J s1 "$L" SessionStart)"
check "S4 a layout root: the first line names gov/reference/session-rules.md" \
  "$([[ "$(first)" == *"; gov/reference/session-rules.md):" ]]; echo $?)" "$(first)"
# The skill's source repository keeps the template, not a copy (S019.T040).
mkdir -p "$W/skills/project-workflow/templates/reference" && echo rules > "$W/skills/project-workflow/templates/reference/session-rules.md"
run SessionStart "$(J s1 "$W" SessionStart)"
check "S5 the skill's source repository: the first line names its template" \
  "$([[ "$(first)" == *"; skills/project-workflow/templates/reference/session-rules.md):" ]]; echo $?)" "$(first)"
rm -rf "$W/skills"; mkdir -p "$W/tools/project-workflow/templates/reference" && echo rules > "$W/tools/project-workflow/templates/reference/session-rules.md"
run SessionStart "$(J s1 "$W" SessionStart)"
check "S5 a vendored copy is not an adoption: still not adopted here" \
  "$([[ "$(first)" == *"not adopted here"* ]]; echo $?)" "$(first)"
rm -rf "$W/tools"

run SessionEnd "$(printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SessionEnd","reason":"other"}' "$W")"
check "E1 an end with a current handover: exit 0, nothing said" "$([ "$rc" -eq 0 ] && [ -z "$out$err" ]; echo $?)" "rc=$rc [$out] [$err]"
git -C "$M" worktree add -q -b agent/S001.T002 "$M-worktrees/S001.T002" >/dev/null 2>&1
run SessionEnd "$(printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SessionEnd","reason":"other"}' "$M-worktrees/S001.T002")"
check "E2 an end with no handover: exit 0, one stderr note naming handover.sh write" \
  "$([ "$rc" -eq 0 ] && [ -z "$out" ] && [ "$(printf '%s\n' "$err" | grep -c .)" -eq 1 ] && [[ "$err" == *"handover.sh write"* ]]; echo $?)" "rc=$rc [$out] [$err]"
git -C "$M" worktree add -q -b agent/claude/S001.T004 "$M-worktrees/S001.T004" >/dev/null 2>&1
run SessionEnd "$(printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SessionEnd","reason":"other"}' "$M-worktrees/S001.T004")"
check "E3 on agent/<tool>/S###.T### a missing handover is noted too (S019.T038)" \
  "$([ "$rc" -eq 0 ] && [[ "$err" == *"handover.sh write"* ]]; echo $?)" "rc=$rc [$out] [$err]"

P() { printf '{"session_id":"%s","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" "$2" "$3"; }
: > "$CALLS"
run PreToolUse "$(P s1 "$W" 'git status')"
check "P1 a command that is not a push runs nothing" "$([ "$rc" -eq 0 ] && [ -z "$out" ] && [ ! -s "$CALLS" ]; echo $?)" "rc=$rc [$out] calls=[$(cat "$CALLS")]"
run PreToolUse "$(P s1 "$W" 'git fetch origin && git push origin HEAD:main')"
check "P2 the session's first push runs doctor.sh --full (the full Vault check)" \
  "$([ "$rc" -eq 0 ] && grep -qx check "$CALLS"; echo $?)" "rc=$rc [$out] calls=[$(cat "$CALLS")]"
check "P2 it never denies or asks" "$(! grep -qE '"permissionDecision" *: *"(deny|ask)"' <<<"$out"; echo $?)" "$out"
: > "$CALLS"
run PreToolUse "$(P s1 "$W" 'git -C . push origin HEAD:main')"
check "P3 the second push in the same session does not run it again" "$([ "$rc" -eq 0 ] && [ ! -s "$CALLS" ]; echo $?)" "calls=[$(cat "$CALLS")]"
run PreToolUse "$(P s2 "$W" 'vgit_origin push origin HEAD:main')"
check "P4 another session's first push (vgit_origin push) runs it" "$(grep -qx check "$CALLS"; echo $?)" "calls=[$(cat "$CALLS")] $out"
printf 'import sys\nopen("%s", "a").write(" ".join(sys.argv[1:]) + "\\n")\nprint("vault: stub reachable")\nsys.exit(3 if sys.argv[1:2] == ["check"] else 0)\n' "$CALLS" > "$T/vault_secrets.py"
run PreToolUse "$(P s3 "$W" 'git push')"
check "P5 a failing full check is told to the model, not a denial" \
  "$([ "$rc" -eq 0 ] && [[ "$out" == *additionalContext* ]] && [[ "$out" == *"WARN vault"* ]] && ! grep -qE '"permissionDecision"' <<<"$out"; echo $?)" "rc=$rc $out"

# P6 (S019.T052): a session in the desktop app's worktree, which holds a stale
# vendored copy, pushes from its task's worktree: the check runs there.
printf 'import sys\nopen("%s", "a").write(" ".join(sys.argv[1:]) + "\\n")\nprint("vault: stub reachable")\n' "$CALLS" > "$T/vault_secrets.py"
A="$M/.claude/worktrees/calm-fox"
git -C "$M" worktree add -q -b claude/calm-fox "$A" >/dev/null 2>&1
mkdir -p "$A/tools/project-workflow"
printf -- '---\nname: project-workflow\nmetadata:\n  version: "9.0.0"\n---\n' > "$A/tools/project-workflow/SKILL.md"
( cd "$A" && git add -A && git commit -qm stale ) >/dev/null
run PreToolUse "$(P s6 "$A" "cd $W && git push origin HEAD:main")"
check "P6 cd <task worktree> && git push: checked there, not in the app's worktree" \
  "$([ "$rc" -eq 0 ] && [[ "$out" != *vendored* ]] && [ -e "$(git -C "$W" rev-parse --absolute-git-dir)/project-workflow-doctor-full.s6" ]; echo $?)" "rc=$rc $out"
run PreToolUse "$(P s7 "$A" "git -C $W push origin HEAD:main")"
check "P6 git -C <task worktree> push: checked there" \
  "$([ "$rc" -eq 0 ] && [[ "$out" != *vendored* ]] && [ -e "$(git -C "$W" rev-parse --absolute-git-dir)/project-workflow-doctor-full.s7" ]; echo $?)" "rc=$rc $out"
run PreToolUse "$(P s8 "$A" "git push origin HEAD:claude/calm-fox")"
check "P6 a plain push from the app's worktree is checked there (the fixture is real)" \
  "$([ "$rc" -eq 0 ] && [[ "$out" == *"WARN vendored"* ]]; echo $?)" "rc=$rc $out"

echo "test-session-hooks.sh: $cases cases, $fails failed"
[ "$fails" -eq 0 ]

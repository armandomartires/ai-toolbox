#!/usr/bin/env bash
# Claude Code SessionStart: doctor.sh's lines and the task's last handover,
# printed to stdout, which Claude Code adds to the session's context
# (S020.T007, ADR-0073 clauses 4-6). A hook cannot block a session, so when
# doctor.sh exits 2 the first line tells the agent to stop and say why.
# Silent outside a project with the project-workflow layer. Always exit 0.
# Tested with Claude Code 2.1.337 (2026-12-13). Codex 0.154.0 runs it too,
# from ~/.codex/hooks.json, on the same input (S020.T008).
set -uo pipefail
. "$(dirname "$0")/common.sh"
in_project || exit 0
doc="$(bash "$SCRIPTS/doctor.sh" -C "$HOOK_CWD" 2>&1)"; drc=$?
if [ "$drc" -eq 2 ]; then
  echo "This session must not go on: project-workflow's doctor.sh stopped it (exit 2). Tell the owner why, quoting the STOP lines below, and do nothing else until they answer."
fi
# The rules file only where it exists: the adapter runs in every project with
# the layer, adopted or not (S019.T039). The skill's source repository follows
# its template, which it keeps in place of a copy (S019.T040); a vendored copy
# of the skill elsewhere does not count.
rules="$PW_ROOT/reference/session-rules.md"
src="skills/project-workflow/templates/reference/session-rules.md"
[ -f "$PW_TOP/$rules" ] || [ ! -f "$PW_TOP/$src" ] || rules="$src"
if [ -f "$PW_TOP/$rules" ]; then
  echo "Session start check (project-workflow doctor.sh, exit $drc; $rules):"
else
  echo "Session start check (project-workflow doctor.sh, exit $drc; the session model is not adopted here: no $rules yet; ai-toolbox's playbook adopt-session-model.md adopts it):"
fi
printf '%s\n' "$doc"
if ho="$(bash "$SCRIPTS/handover.sh" -C "$HOOK_CWD" read 2>/dev/null)"; then
  echo
  echo "Last handover (handover.sh read; for this task's branch, else the newest):"
  printf '%s\n' "$ho"
fi
exit 0

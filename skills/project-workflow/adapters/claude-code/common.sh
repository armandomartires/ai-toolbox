# Sourced by the Claude Code session hooks (S020.T007, ADR-0073 clause 6).
# Reads the hook input on stdin once and sets:
#   HOOK_JSON  the input; HOOK_CWD  its cwd (else $PWD); HOOK_SESSION  session_id
#   SCRIPTS    project-workflow's scripts/, beside this adapter
# and `in_project`: true when HOOK_CWD is in a git repository that has the
# project-workflow layer (.ai-layout.json's root, else .ai/), and then sets
# PW_TOP (the repository's top) and PW_ROOT (that root, relative to it).
# Outside one the hooks say nothing: they are installed for every project.
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../scripts" && pwd)"
HOOK_JSON="$(cat)"
hook_field() {  # hook_field <dotted.path>
  printf '%s' "$HOOK_JSON" | python3 -c 'import json,sys
try: v=json.load(sys.stdin)
except Exception: v={}
for k in sys.argv[1].split("."): v=v.get(k,"") if isinstance(v,dict) else ""
sys.stdout.write(v if isinstance(v,str) else "")' "$1" 2>/dev/null
}
HOOK_CWD="$(hook_field cwd)"; HOOK_CWD="${HOOK_CWD:-$PWD}"
HOOK_SESSION="$(hook_field session_id)"
for v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; do unset "$v"; done
in_project() {
  local top root
  PW_TOP=""; PW_ROOT=""
  top="$(git -C "$HOOK_CWD" rev-parse --show-toplevel 2>/dev/null)" || return 1
  root="$(python3 -c 'import json,sys
try: v=json.load(open(sys.argv[1])).get("root",".ai")
except Exception: v=".ai"
print((v or ".ai").rstrip("/"))' "$top/.ai-layout.json" 2>/dev/null)"
  [ -d "$top/${root:-.ai}" ] || return 1
  PW_TOP="$top"; PW_ROOT="${root:-.ai}"
}

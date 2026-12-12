#!/usr/bin/env bash
# Prove scripts/check-mods.py's rules 0, 7 and 8 offline. Rule 0 (TASK-0233,
# ADR-0054): a mod has claude/.claude-plugin/plugin.json, and a core/ folder
# imports no harness API. Rule 7 (TASK-0188,
# ADR-0043, ADR-0071): every mods/*/claude/hooks/design.tsx is a byte-identical copy of the
# template's, and a mod whose hooks draw carries one; the table held
# hooks/sessions.ts too until ADR-0048 (TASK-0207). Rule 8 (TASK-0193,
# ADR-0044): a mod that reads another mod's $.state mirrors that part of the
# owner's contract, and the mirror agrees with it.
#
# Each case builds a throwaway root with a template and one mod, then runs
# the check against it. Hermetic: a mktemp directory, no git, no network;
# tests/validate.sh runs it.
#
# WHAT THIS PROVES: rule 7 passes identical copies and a mod that draws
# nothing, fails a differing copy, a drawing mod without one, and a copy
# without its owner, and ignores a file outside its table (S7); rule 8 passes an agreeing mirror and fails a field the
# owner lacks or types otherwise, a union that differs, a state key the
# owner lacks, and another mod's state read with no mirror. WHAT IT DOES
# NOT PROVE: that the module is right (mods/_template/claude/hooks/design.test.tsx),
# or that a reader handles the owner's values (each mod's own tests, run by
# tests/test-mods.sh).
#
# Usage: tests/test-check-mods.sh [path/to/check-mods.py]
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
script="${1:-$here/scripts/check-mods.py}"
[ -f "$script" ] || { echo "FAIL: no script at $script"; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fails=0; cases=0
check() {  # check <name> <condition-exit-status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}

# mod <root> <dir> <register body>: a mod that passes rules 1 to 6.
mod() {
  local d="$1/mods/$2" p="$1/mods/$2/claude"
  mkdir -p "$p/.claude-plugin" "$p/hooks"
  printf '{"name": "%s", "description": "A mod."}\n' "${3:-$2}" > "$p/.claude-plugin/plugin.json"
  printf '{"modules": ["./register.tsx"]}\n' > "$p/hooks/hooks.json"
  printf '%s\n' "${4:-export const register = () => {}}" > "$p/hooks/register.tsx"
  echo "# $2" > "$d/README.md"
}
# root <name>: a root whose template owns a design.tsx.
root() {
  local r="$tmp/$1"
  mod "$r" _template my-mod
  echo "export const DESIGN = 'v2'" > "$r/mods/_template/claude/hooks/design.tsx"
  echo "$r"
}
run() { out="$(python3 "$script" "$1" 2>&1)"; rc=$?; }
DRAW="on('ui.render', { component: 'Pane' }, () => null)"

r="$(root same)"; mod "$r" pane pane "$DRAW"; cp "$r/mods/_template/claude/hooks/design.tsx" "$r/mods/pane/claude/hooks/"
run "$r"; check "S1 an identical copy passes" "$rc" "$out"

r="$(root plain)"; mod "$r" quiet
run "$r"; check "S2 a mod that draws nothing needs no copy" "$rc" "$out"

r="$(root differs)"; mod "$r" pane pane "$DRAW"; echo "export const DESIGN = 'v1'" > "$r/mods/pane/claude/hooks/design.tsx"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane: hooks/design.tsx differs from its owner"* ]]
check "S3 a differing copy fails, naming the mod" $? "$out"

r="$(root missing)"; mod "$r" pane pane "$DRAW"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane: draws (ui.render) without hooks/design.tsx; cp mods/_template/claude/hooks/design.tsx"* ]]
check "S4 a drawing mod without a copy fails, with the cp to run" $? "$out"

r="$(root test-only)"; mod "$r" pane; echo "$DRAW" > "$r/mods/pane/claude/hooks/view.test.tsx"
run "$r"; check "S5 a test file that draws does not count" "$rc" "$out"

r="$(root orphan)"; mod "$r" pane; echo "x" > "$r/mods/pane/claude/hooks/design.tsx"; rm "$r/mods/_template/claude/hooks/design.tsx"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"owner mods/_template/claude/hooks/design.tsx is missing"* ]]
check "S6 a copy without its owner fails" $? "$out"

# A file outside rule 7's table is not checked (ADR-0048 dropped hooks/sessions.ts from it).
r="$(root sess-free)"; mod "$r" agent-watch; echo "export const tree = 1" > "$r/mods/agent-watch/claude/hooks/sessions.ts"
mod "$r" pane; echo "export const tree = 2" > "$r/mods/pane/claude/hooks/sessions.ts"
run "$r"; check "S7 a sessions.ts that differs between mods passes: it is no shared module" "$rc" "$out"

# owner <root>: a mod "own" whose contract a reader mirrors.
owner() {
  mod "$1" own
  mkdir -p "$1/mods/own/claude/types"
  cat > "$1/mods/own/claude/types/index.d.ts" <<'EOF'
export type Status = 'queued' | 'done'

export type Job = {
  id: string
  /** When it ended. */
  endedAt?: number
  status: Status
}

declare module 'claude-code' {
  interface PluginState {
    'own': {
      jobs: Job[]
    }
  }
}
EOF
}
# reader <root> <job fields> [status union] [state key line] [comment]:
# a mod "reader" mirroring own's contract; a fifth argument replaces the
# MIRROR comment.
reader() {
  local note union key
  note='// MIRROR of mods/own/claude/types/index.d.ts. Each `Own<Name>` is the owner'"'"'s `<Name>`.'
  [ $# -ge 5 ] && note="$5"
  union="${3:-}"; [ -n "$union" ] || union="'queued' | 'done'"
  key="${4:-}"; [ -n "$key" ] || key='jobs: OwnJob[]'
  mod "$1" reader
  mkdir -p "$1/mods/reader/claude/types"
  printf '%s\n' "$note" "export type OwnStatus = $union" "" "export type OwnJob = {" "$2" "}" "" \
    "declare module 'claude-code' {" "  interface PluginState {" "    'own': {" "      $key" "    }" "  }" "}" \
    > "$1/mods/reader/claude/types/index.d.ts"
}
mirror_root() { local r; r="$(root "$1")"; owner "$r"; echo "$r"; }

r="$(mirror_root agree)"; reader "$r" "  id: string
  status: OwnStatus"
run "$r"; check "M1 a mirror that agrees with its owner passes, a subset of fields" "$rc" "$out"

r="$(mirror_root field)"; reader "$r" "  id: string
  endedAt: number"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"OwnJob.endedAt is ': number', own's Job.endedAt is '?: number'"* ]]
check "M2 a field typed otherwise than the owner's fails, naming both" $? "$out"

r="$(mirror_root missing-field)"; reader "$r" "  name: string"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"OwnJob.name is not a field of own's Job"* ]]
check "M3 a field the owner lacks fails" $? "$out"

r="$(mirror_root union)"; reader "$r" "  id: string" "'queued' | 'done' | 'lost'"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"OwnStatus is"*"own's Status is"* ]]
check "M4 a union that differs from the owner's fails" $? "$out"

r="$(mirror_root key)"; reader "$r" "  id: string" "" "jobs: OwnJob[]
      paused: boolean"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"reads \$.state 'own'.paused, which mods/own/claude/types/index.d.ts does not declare"* ]]
check "M5 a state key the owner lacks fails" $? "$out"

r="$(mirror_root unmirrored)"; reader "$r" "  id: string" "" "" "// reads own's jobs"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"declares mods/own's \$.state without a MIRROR comment"* ]]
check "M6 another mod's state read with no mirror fails" $? "$out"

# A manifest's optional category: kebab-case passes; an empty, upper-case or non-string one fails.
for c in '"category": "task-planning"'; do
  r="$(root cat-ok)"; mod "$r" pane
  printf '{"name": "pane", "description": "A mod.", %s}\n' "$c" > "$r/mods/pane/claude/.claude-plugin/plugin.json"
  run "$r"; check "C1 a kebab-case category passes" "$rc" "$out"
done
i=1
for c in '"category": ""' '"category": "Planning"' '"category": "two words"' '"category": 3'; do
  i=$((i + 1))
  r="$(root "cat-bad$i")"; mod "$r" pane
  printf '{"name": "pane", "description": "A mod.", %s}\n' "$c" > "$r/mods/pane/claude/.claude-plugin/plugin.json"
  run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"plugin.json category"*"lowercase kebab-case"* ]]
  check "C$i a bad category fails ($c)" $? "$out"
done

# Rule 7's import and rule 9 (ADR-0053), once the template owns a handle.tsx: a root <name> whose template owns both.
hroot() { local r; r="$(root "$1")"; echo "export default 1" > "$r/mods/_template/claude/hooks/handle.tsx"; echo "$r"; }
both() { cp "$1/mods/_template/claude/hooks/design.tsx" "$1/mods/_template/claude/hooks/handle.tsx" "$1/mods/$2/claude/hooks/"; }

r="$(hroot no-handle)"; mod "$r" pane pane "$DRAW"; cp "$r/mods/_template/claude/hooks/design.tsx" "$r/mods/pane/claude/hooks/"; echo "const x = { resize: 1 }" >> "$r/mods/pane/claude/hooks/register.tsx"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane: carries hooks/design.tsx without hooks/handle.tsx"* ]]
check "H1 a design.tsx without the handle.tsx it imports fails, with the cp to run" $? "$out"

r="$(hroot no-resize)"; mod "$r" pane pane "$DRAW"; both "$r" pane
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane: draws a Pane whose panels take no resize handle"* ]]
check "H2 a mod that draws a Pane with no resizable panel fails" $? "$out"

r="$(hroot resized)"; mod "$r" pane pane "$DRAW"; both "$r" pane; echo "const x = { resize: 1 }" >> "$r/mods/pane/claude/hooks/register.tsx"
run "$r"; check "H3 a Pane with a resizable panel passes" "$rc" "$out"

r="$(hroot output-only)"; mod "$r" rows rows "on('ui.render', { component: 'CommandOutput' }, () => null)"; both "$r" rows
run "$r"; check "H4 a mod that draws no Pane needs no resize" "$rc" "$out"

# Rule 0 (ADR-0054): a mod's Claude Code plugin is claude/, and core/ imports no harness API.
r="$(root no-claude)"; mkdir -p "$r/mods/bare"; echo "# bare" > "$r/mods/bare/README.md"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/bare: missing claude/"* ]] && [[ "$out" == *"claude/.claude-plugin/plugin.json"* ]]
check "G1 a mod without claude/.claude-plugin/plugin.json fails" $? "$out"

r="$(root old-layout)"; mod "$r" pane; mkdir -p "$r/mods/pane/.claude-plugin"; mv "$r/mods/pane/claude/.claude-plugin/plugin.json" "$r/mods/pane/.claude-plugin/"; rmdir "$r/mods/pane/claude/.claude-plugin"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane/claude/.claude-plugin/plugin.json: missing manifest"* ]]
check "G2 a plugin.json left outside claude/ fails" $? "$out"

core() {  # core <root> <file body>: a mod "pane" with a core/model.ts
  mod "$1" pane; mkdir -p "$1/mods/pane/core"; printf '%s
' "$2" > "$1/mods/pane/core/model.ts"
}
r="$(root core-pure)"; core "$r" "import { route } from './router'
export const x = route"
run "$r"; check "G3 a core/ that imports only itself passes" "$rc" "$out"

r="$(root core-claude)"; core "$r" "import { register } from '../claude/hooks/register'"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane/core/model.ts: core/ must import no harness API"*"claude/ folder"* ]]
check "G4 a core/ that imports from claude/ fails" $? "$out"

r="$(root core-pkg)"; core "$r" "import { atom } from 'claude-code'"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"core/ must import no harness API"*"harness package claude-code"* ]]
check "G5 a core/ that imports the claude-code package fails" $? "$out"

r="$(root core-opencode)"; core "$r" "const p = require('@opencode-ai/plugin')"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"harness package @opencode-ai/plugin"* ]]
check "G6 a core/ that requires an OpenCode package fails" $? "$out"

r="$(root core-comment)"; core "$r" "// import { atom } from 'claude-code' stays a comment
export const y = 1"
run "$r"; check "G7 a harness import named only in a comment passes" "$rc" "$out"

# Rule 10 (TASK-0254): a harness folder carries byte-identical copies of the core/ modules it uses.
r="$(root core-copies)"; core "$r" "export const z = 1"; mkdir -p "$r/mods/pane/opencode" "$r/mods/pane/core"
cp "$r/mods/pane/core/model.ts" "$r/mods/pane/claude/hooks/model.ts"; cp "$r/mods/pane/core/model.ts" "$r/mods/pane/opencode/model.ts"
printf 'test\n' > "$r/mods/pane/core/model.test.ts"; printf 'mine\n' > "$r/mods/pane/opencode/model.test.ts"
run "$r"; check "G8 identical copies in claude/ and opencode/ pass; a test file is no owner" "$rc" "$out"

r="$(root core-drift)"; core "$r" "export const z = 1"; mkdir -p "$r/mods/pane/codex/scripts"
printf 'export const z = 2\n' > "$r/mods/pane/codex/scripts/model.ts"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane/codex/scripts/model.ts: differs from its owner mods/pane/core/model.ts"*"rule 10"* ]]
check "G9 a copy in codex/ that differs from core/ fails" $? "$out"

# Rule 11 (S019.T027): a codex/ port is laid out as Codex 0.154 loads it.
cx() {  # cx <root>: a mod "pane" with a well-formed codex/ bundle
  mod "$1" pane; mkdir -p "$1/mods/pane/codex/.codex-plugin"
  printf '{"name": "pane"}\n' > "$1/mods/pane/codex/.codex-plugin/plugin.json"
  printf '{"mcpServers": {"pane": {"command": "node", "args": ["./s.ts"], "cwd": "."}}}\n' > "$1/mods/pane/codex/.mcp.json"
}
r="$(root codex-ok)"; cx "$r"
run "$r"; check "X1 a codex/ bundle with .codex-plugin/plugin.json and a relative .mcp.json passes" "$rc" "$out"
r="$(root codex-flat)"; cx "$r"; mv "$r/mods/pane/codex/.codex-plugin/plugin.json" "$r/mods/pane/codex/plugin.json"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane/codex: missing .codex-plugin/plugin.json"*"rule 11"* ]] && [[ "$out" == *"plugin.json at the bundle root is not read by Codex"* ]]
check "X2 a manifest at the bundle root fails, naming .codex-plugin/plugin.json" $? "$out"
r="$(root codex-mcp)"; cx "$r"; mv "$r/mods/pane/codex/.mcp.json" "$r/mods/pane/codex/mcp.json"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mcp.json at the bundle root is not read by Codex; use .mcp.json"* ]]
check "X3 an mcp.json without the dot fails" $? "$out"
r="$(root codex-root)"; cx "$r"; printf '{"mcpServers": {"pane": {"command": "node", "args": ["${PLUGIN_ROOT}/s.ts"]}}}\n' > "$r/mods/pane/codex/.mcp.json"
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *'.mcp.json: names ${PLUGIN_ROOT}'*"rule 11"* ]]
check "X4 \${PLUGIN_ROOT} in .mcp.json fails" $? "$out"

# Rule 3's length: the organization plugin library refuses a description over 500 characters.
long() { printf '{"name": "pane", "description": "%s"}\n' "$(printf 'x%.0s' $(seq "$2"))" > "$1/mods/pane/claude/.claude-plugin/plugin.json"; }
r="$(root desc-max)"; mod "$r" pane; long "$r" 500
run "$r"; [ "$rc" -eq 0 ]
check "D1 a 500-character description passes" $? "$out"
r="$(root desc-long)"; mod "$r" pane; long "$r" 501
run "$r"; [ "$rc" -eq 1 ] && [[ "$out" == *"mods/pane: plugin.json description is 501 characters; the organization plugin library refuses more than 500"* ]]
check "D2 a 501-character description fails, naming the limit" $? "$out"

echo "test-check-mods.sh: $((cases - fails))/$cases passed"
[ "$fails" -eq 0 ]

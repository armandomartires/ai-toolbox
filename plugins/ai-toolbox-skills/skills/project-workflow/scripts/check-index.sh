#!/usr/bin/env bash
# Prove ai_index.py and check_docs_only.py on throwaway copies of
# fixtures/index/ and fixtures/index-handwritten/.
#
# WHAT THIS PROVES: generate fills the GENERATED blocks from the briefs and
# touches no byte outside them; a second run changes nothing; check fails on a
# stale block, on an edit inside a block, and on a wrong stated size, and passes
# on an edit outside one; roll-off moves the oldest closed rows to the archive,
# never moves an open sprint, and the archive only grows; `repair` resolves a
# real rebase conflict that lies inside generated blocks and refuses one that
# does not; adopt adds the markers without dropping a row; a forge tracker is
# "not applicable"; a malformed config or marker is refused, never guessed past;
# the generated sprint table is read by the dashboard's own parser; the fast
# lane qualifies only docs-only, non-plan, unlabelled changes, and only when on.
# The adopt --view pointer names the running script's path inside the repo (a vendored
# or root-level copy), is rewritten when wrong, and is kept by a script outside the repo.
# View mode (no markers): `show` prints what `generate` writes, writes
# nothing; `check` then fails an unreadable brief; two sprint-adding branches
# rebase with no conflict (they do conflict with committed blocks); the
# dashboard reads the same rows; `adopt --view` adds no marker.
# WHAT IT DOES NOT PROVE: any project's real corpus (run `check` there), the CI
# snippets on a real runner, or a merge service's own copy of the path rule.
set -uo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
      GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE \
      GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM

HERE="$(cd "$(dirname "$0")" && pwd)"
SKILL="$(dirname "$HERE")"
IDX="${AI_INDEX_UNDER_TEST:-$HERE/ai_index.py}"
DOCS="$HERE/check_docs_only.py"
FIX="$SKILL/fixtures"

command -v python3 >/dev/null 2>&1 || { echo "check-index.sh: MISSING prerequisite: python3" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "check-index.sh: MISSING prerequisite: git" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export PYTHONDONTWRITEBYTECODE=1

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "  ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
fails() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
has()   { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }
exits() { # description, expected code, command...
  local d="$1" want="$2"; shift 2
  "$@" >"$TMP/out" 2>&1; local got=$?
  if [ "$got" -eq "$want" ]; then ok "$d"; else bad "$d (exit $got, wanted $want)"; fi
}

idx() { python3 "$IDX" "$@"; }
fresh() { rm -rf "$TMP/p"; cp -R "$FIX/index" "$TMP/p"; P="$TMP/p"; }
outside() { # the file with every generated block's content removed
  python3 - "$1" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
print(re.sub(r"(<!-- GENERATED:([a-z-]+) START -->).*?(<!-- GENERATED:\2 END -->)", r"\1\3", t, flags=re.S), end="")
PY
}

echo "== generate and check"
fresh
for f in 20.PLAN.md 30.ROADMAP.md; do outside "$P/.ai/$f" > "$TMP/$f.before"; done
fails "check fails before the first generate" idx check --repo "$P"
exits "generate exits 0" 0 idx generate --repo "$P"
for f in 20.PLAN.md 30.ROADMAP.md; do
  outside "$P/.ai/$f" > "$TMP/$f.after"
  check "$f: not one byte outside the blocks changed" cmp -s "$TMP/$f.before" "$TMP/$f.after"
done
has "$P/.ai/20.PLAN.md" '| `S002.T001_Cache` | in progress |'            && ok "in flight lists the open task" || bad "in flight lists the open task"
has "$P/.ai/20.PLAN.md" '**`S002_Performance`**'                           && ok "current sprint is the newest open one" || bad "current sprint is the newest open one"
has "$P/.ai/20.PLAN.md" 'close sign-off: confirm the cache size.'          && ok "attention comes from the Owner attention field" || bad "attention comes from the Owner attention field"
lacks "$P/.ai/20.PLAN.md" 'S003_Docs`'                                      && ok "an all-cancelled sprint is not 'recently completed'" || bad "an all-cancelled sprint is not 'recently completed'"
has "$P/.ai/20.PLAN.md" 'Last updated: <!-- GENERATED:last-updated START -->2026-01-12' && ok "last updated is the newest brief date" || bad "last updated is the newest brief date"
has "$P/.ai/30.ROADMAP.md" '| `S001_Foundation` | 2026-01-02 → 2026-01-05 | 2/2 | The first sprint: repository, CI and a linter. |' && ok "history row: dates, done/total, Sprint theme field" || bad "history row: dates, done/total, Sprint theme field"
has "$P/.ai/30.ROADMAP.md" '| `S002_Performance` | 2026-01-08 → | 0/2 |'   && ok "an open sprint has an open end date" || bad "an open sprint has an open end date"
lacks "$P/.ai/20.PLAN.md" 'change record'                                    && ok "a .change-record.md file is not a brief" || bad "a .change-record.md file is not a brief"
cp -R "$P" "$TMP/p1"
exits "a second generate says up to date" 0 idx generate --repo "$P"
check "a second generate changes not one byte" diff -r "$TMP/p1" "$P"
exits "check passes on a generated tree" 0 idx check --repo "$P"

echo "== drift is caught"
sed -i 's/^\*\*Status\*\*: in progress.*/**Status**: completed/' "$P/.ai/tasks/S002.T001_Cache.md"
exits "check fails when a brief changed and the blocks did not" 1 idx check --repo "$P"
has "$TMP/out" '-| `S002.T001_Cache` | in progress' && ok "the diff names the stale row" || bad "the diff names the stale row"
idx generate --repo "$P" >/dev/null
lacks "$P/.ai/20.PLAN.md" 'S002.T001_Cache` | in progress' && ok "regenerating drops the closed task from in flight" || bad "regenerating drops the closed task from in flight"
exits "check passes again" 0 idx check --repo "$P"
sed -i 's/^Nothing currently blocked (hand-written)\./Blocked on X./' "$P/.ai/20.PLAN.md"
exits "an edit outside the blocks is not drift" 0 idx check --repo "$P"
sed -i 's/^| `S001_Foundation` | 2026-01-02/| `S001_Foundation` | 2099-01-02/' "$P/.ai/30.ROADMAP.md"
exits "a hand edit inside a block is drift" 1 idx check --repo "$P"
idx generate --repo "$P" >/dev/null
sed -i 's/Counted size: <!-- GENERATED:size START -->[0-9,]*/Counted size: <!-- GENERATED:size START -->1/' "$P/.ai/30.ROADMAP.md"
exits "a wrong stated size is drift" 1 idx check --repo "$P"
idx generate --repo "$P" >/dev/null
SZ="$(python3 - "$P/.ai/30.ROADMAP.md" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"<!-- GENERATED:size START -->([0-9,]*)<!-- GENERATED:size END -->", t)
print(m.group(1).replace(",", ""), len(re.sub(r"(<!-- GENERATED:size START -->).*?(<!-- GENERATED:size END -->)", r"\1\2", t).encode()))
PY
)"
[ "${SZ% *}" = "${SZ#* }" ] && ok "the stated size equals the counted bytes" || bad "the stated size equals the counted bytes ($SZ)"

echo "== unreadable briefs, config and markers"
fresh
printf '# S004.T001_Broken\n\n**Status**: ???\n**Sprint**: `S004_X`\n' > "$P/.ai/tasks/S004.T001_Broken.md"
exits "an unreadable status is a warning by default" 0 idx generate --repo "$P"
has "$TMP/out" "S004.T001_Broken.md" && ok "  ... and names the brief" || bad "  ... and names the brief"
printf '{"index": {"strict": true}}\n' > "$P/.ai-workflow.json"
exits "with strict it fails check" 1 idx check --repo "$P"
printf '{"index": {"nope": 1}}\n' > "$P/.ai-workflow.json"
exits "an unknown config key is refused" 2 idx check --repo "$P"
printf '{"author_repair": {"enabled": true}}\n' > "$P/.ai-workflow.json"
exits "author repair without an authorizing ADR is refused" 2 idx check --repo "$P"
printf '{"author_repair": {"enabled": true, "authorized_by": "ADR-0099"}}\n' > "$P/.ai-workflow.json"
exits "author repair with an ADR but no pause_label is refused" 2 idx check --repo "$P"
printf '{"author_repair": {"enabled": true, "authorized_by": "ADR-0099", "pause_label": "bots::stop"}}\n' > "$P/.ai-workflow.json"
exits "author repair with one is accepted" 0 idx generate --repo "$P"
rm "$P/.ai-workflow.json"
sed -i 's/<!-- GENERATED:plan-in-flight END -->//' "$P/.ai/20.PLAN.md"
exits "a marker without its END is refused" 2 idx generate --repo "$P"
fresh
sed -i 's/GENERATED:plan-in-flight/GENERATED:made-up/g' "$P/.ai/20.PLAN.md"
exits "an unknown block id is refused" 2 idx generate --repo "$P"
fresh
printf 'tracker = gitlab\ngitlab_project = g/n\n' > "$P/tracker.conf"
exits "a forge tracker is not applicable (exit 2)" 2 idx check --repo "$P"
has "$TMP/out" "not applicable" && ok "  ... and says so" || bad "  ... and says so"

echo "== legacy briefs"
fresh
printf '# TASK-0009 - Old shape\n\n## Objective\nDo the old thing. It is old.\n\n## Status\n- Status: done   # planned|ready|in_progress|blocked|review|done|cancelled\n- Created: 2026-02-01\n- Updated: 2026-02-03\n' > "$P/.ai/tasks/S004.T001_OldShape.md"
exits "a brief in the older '## Status' shape reads without a warning" 0 idx generate --repo "$P"
lacks "$TMP/out" "warning" && ok "  ... no warning" || bad "  ... no warning"
has "$P/.ai/30.ROADMAP.md" '| `S004` | 2026-02-01 → 2026-02-03 | 1/1 | Do the old thing. |' && ok "  ... and its row uses the Objective's first sentence" || bad "  ... and its row uses the Objective's first sentence"

echo "== size budget and roll-off"
fresh
printf '{"index": {"roadmap_budget_bytes": 560}}\n' > "$P/.ai-workflow.json"
idx generate --repo "$P" >/dev/null
check "roll-off creates the archive" test -f "$P/.ai/archive/30.ROADMAP.archive.md"
has "$P/.ai/archive/30.ROADMAP.archive.md" '`S001_Foundation`' && ok "the oldest closed sprint moved to the archive" || bad "the oldest closed sprint moved to the archive"
lacks "$P/.ai/30.ROADMAP.md" '`S001_Foundation`' && ok "  ... and left the roadmap" || bad "  ... and left the roadmap"
has "$P/.ai/30.ROADMAP.md" '`S002_Performance`' && ok "an open sprint never rolls off" || bad "an open sprint never rolls off"
has "$P/.ai/30.ROADMAP.md" 'Earlier sprints: see `archive/30.ROADMAP.archive.md`.' && ok "a pointer line is left behind" || bad "a pointer line is left behind"
exits "check passes with the archive" 0 idx check --repo "$P"
printf '{"index": {"roadmap_budget_bytes": 100000}}\n' > "$P/.ai-workflow.json"
idx generate --repo "$P" >/dev/null
has "$P/.ai/archive/30.ROADMAP.archive.md" '`S001_Foundation`' && ok "the archive only grows: a larger budget does not take a row back" || bad "the archive only grows: a larger budget does not take a row back"
printf '{"index": {"roadmap_budget_bytes": 10}}\n' > "$P/.ai-workflow.json"
exits "nothing left to roll off: check fails and says so" 1 idx check --repo "$P"
has "$TMP/out" "over its 10-byte budget" && ok "  ... naming the budget" || bad "  ... naming the budget"
fresh
printf '{"index": {"roadmap_budget_bytes": 600, "rolloff": "shorten"}}\n' > "$P/.ai-workflow.json"
idx generate --repo "$P" >/dev/null
has "$P/.ai/30.ROADMAP.md" 'closed; see `tasks/S001.*`' && ok "shorten keeps the row, shortened in place" || bad "shorten keeps the row, shortened in place"
check "  ... and writes no archive" test ! -e "$P/.ai/archive/30.ROADMAP.archive.md"
fresh
printf '{"index": {"sprint_order": "asc"}}\n' > "$P/.ai-workflow.json"
idx generate --repo "$P" >/dev/null
test "$(grep -n 'S001_Foundation`' "$P/.ai/30.ROADMAP.md" | cut -d: -f1)" -lt "$(grep -n 'S002_Performance`' "$P/.ai/30.ROADMAP.md" | cut -d: -f1)" && ok "sprint_order asc puts the oldest first" || bad "sprint_order asc puts the oldest first"

echo "== the dashboard reads the generated table"
fresh
idx generate --repo "$P" >/dev/null
python3 - "$SKILL/dashboard" "$P/.ai" >"$TMP/dash" 2>&1 <<'PY' && ok "pm_collect.parse_sprint_table reads every generated row" || { bad "pm_collect.parse_sprint_table reads every generated row"; cat "$TMP/dash"; }
import sys
sys.path.insert(0, sys.argv[1])
import pm_collect
rows, defects = pm_collect.parse_sprint_table(sys.argv[2])
assert sorted(rows) == ["S001", "S002", "S003"], sorted(rows)
assert rows["S001"]["start"] == "2026-01-02" and rows["S001"]["end"] == "2026-01-05", rows["S001"]
assert rows["S002"]["ongoing"] is False and rows["S002"]["end"] is None or rows["S002"]["end"] == "2026-01-08", rows["S002"]
assert "linter" in rows["S001"]["theme"], rows["S001"]
assert not defects, defects
PY

echo "== repair: a real rebase conflict inside generated blocks"
fresh
git -C "$P" init -q -b main && git -C "$P" config user.email t@t.invalid && git -C "$P" config user.name t
idx generate --repo "$P" >/dev/null
git -C "$P" add -A && git -C "$P" commit -qm base
git -C "$P" checkout -qb agent/a
sed -i 's/^\*\*Status\*\*: not started/**Status**: in progress/; s/^\*\*Updated\*\*: 2026-01-08/**Updated**: 2026-01-20/' "$P/.ai/tasks/S002.T002_Metrics.md"
idx generate --repo "$P" >/dev/null && git -C "$P" commit -qam "a: start metrics"
git -C "$P" checkout -q main
sed -i 's/^\*\*Status\*\*: not started/**Status**: blocked/; s/^\*\*Updated\*\*: 2026-01-08/**Updated**: 2026-01-21/' "$P/.ai/tasks/S002.T002_Metrics.md"
sed -i 's/^\*\*Updated\*\*: 2026-01-10/**Updated**: 2026-01-22/' "$P/.ai/tasks/S002.T001_Cache.md"
idx generate --repo "$P" >/dev/null && git -C "$P" commit -qam "main: block metrics"
git -C "$P" checkout -q agent/a
git -C "$P" rebase main >/dev/null 2>&1
fails "the rebase stops on a conflict in the plan" git -C "$P" diff --quiet --diff-filter=U
has "$P/.ai/20.PLAN.md" "<<<<<<<" && ok "  ... with conflict markers in 20.PLAN.md" || bad "  ... with conflict markers in 20.PLAN.md"
# the brief itself conflicts here (both sides edited it), so repair must refuse
exits "a conflict in a brief is not repaired (exit 3)" 3 idx repair --repo "$P"
has "$P/.ai/20.PLAN.md" "<<<<<<<" && ok "  ... and changed nothing" || bad "  ... and changed nothing"
git -C "$P" rebase --abort >/dev/null 2>&1
# a clean case: the two branches edit DIFFERENT briefs
git -C "$P" checkout -q main && git -C "$P" reset -q --hard HEAD~1
git -C "$P" checkout -q agent/a && git -C "$P" reset -q --hard HEAD~1
sed -i 's/^\*\*Status\*\*: not started/**Status**: in progress/; s/^\*\*Updated\*\*: 2026-01-08/**Updated**: 2026-01-20/' "$P/.ai/tasks/S002.T002_Metrics.md"
idx generate --repo "$P" >/dev/null && git -C "$P" commit -qam "a: start metrics"
git -C "$P" checkout -q main
sed -i 's/^\*\*Status\*\*: in progress.*/**Status**: review/; s/^\*\*Updated\*\*: 2026-01-10/**Updated**: 2026-01-21/' "$P/.ai/tasks/S002.T001_Cache.md"
idx generate --repo "$P" >/dev/null && git -C "$P" commit -qam "main: review cache"
git -C "$P" checkout -q agent/a
git -C "$P" rebase main >/dev/null 2>&1
fails "the rebase stops on a generated-block conflict" git -C "$P" diff --quiet --diff-filter=U
exits "repair resolves it by regenerating" 0 idx repair --repo "$P"
lacks "$P/.ai/20.PLAN.md" "<<<<<<<" && ok "  ... no conflict marker is left" || bad "  ... no conflict marker is left"
git -C "$P" add -A && GIT_EDITOR=true git -C "$P" rebase --continue >/dev/null 2>&1
check "the rebase finishes" test -z "$(git -C "$P" status --porcelain)" 
exits "check passes after the repaired rebase" 0 idx check --repo "$P"
has "$P/.ai/20.PLAN.md" '| `S002.T001_Cache` | review |' && has "$P/.ai/20.PLAN.md" '| `S002.T002_Metrics` | in progress |' \
  && ok "  ... and the result holds both branches' changes" || bad "  ... and the result holds both branches' changes"
# a hunk outside the blocks needs judgement
git -C "$P" checkout -q main
sed -i 's/^Hand-written intro, never touched\./Edited on main./' "$P/.ai/20.PLAN.md"; git -C "$P" commit -qam "main: edit intro"
git -C "$P" checkout -q -b agent/b HEAD~1
sed -i 's/^Hand-written intro, never touched\./Edited on b./' "$P/.ai/20.PLAN.md"; git -C "$P" commit -qam "b: edit intro"
git -C "$P" rebase main >/dev/null 2>&1
exits "a conflict outside the blocks is refused (exit 3)" 3 idx repair --repo "$P"
git -C "$P" rebase --abort >/dev/null 2>&1

echo "== adopt a hand-written plan and roadmap"
rm -rf "$TMP/h"; cp -R "$FIX/index-handwritten" "$TMP/h"; H="$TMP/h"
cp -R "$H" "$TMP/h0"
exits "adopt is a dry run by default" 0 idx adopt --repo "$H"
check "  ... and changes not one byte" diff -r "$TMP/h0" "$H"
has "$TMP/out" "1 row(s) have no brief" && ok "  ... and reports the row that has no brief" || bad "  ... and reports the row that has no brief"
exits "adopt --write succeeds" 0 idx adopt --repo "$H" --write
exits "check passes after adopt" 0 idx check --repo "$H"
has "$H/.ai/archive/30.ROADMAP.archive.md" '`S001_Old`' && ok "the hand-written row survives in the archive" || bad "the hand-written row survives in the archive"
has "$H/.ai/30.ROADMAP.md" 'Earlier sprints: see' && ok "the roadmap points at it" || bad "the roadmap points at it"
has "$H/.ai/30.ROADMAP.md" 'Rows are hand-written.' && ok "text outside the table is kept" || bad "text outside the table is kept"
has "$H/.ai/20.PLAN.md" 'Nothing currently blocked.' && ok "an unmarked section (Blocked) stays hand-written" || bad "an unmarked section (Blocked) stays hand-written"
exits "a second adopt has nothing to do" 0 idx adopt --repo "$H" --write

echo "== the docs-only fast lane"
fresh
D() { python3 "$DOCS" "$@"; }
printf '.ai/tasks/S002.T001_Cache.md\n.ai/20.PLAN.md\n' > "$TMP/docs"
exits "the lane is off by default: a docs-only change does not qualify" 1 bash -c "D() { python3 '$DOCS' \"\$@\"; }; D verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
exits "the guard is silent while the lane is off" 0 bash -c "python3 '$DOCS' guard --repo '$P' --paths-from-stdin --claims-docs-only < <(printf 'src/x.py\n')"
printf '{"fast_lane": {"enabled": true, "blocking_labels": ["risk::high", "hold"]}}\n' > "$P/.ai-workflow.json"
v() { python3 "$DOCS" "$@"; }
exits ".ai-only paths qualify" 0 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
exits "a code path disqualifies" 1 bash -c "printf '.ai/20.PLAN.md\nsrc/app.py\n' | python3 '$DOCS' verdict --repo '$P' --paths-from-stdin"
has "$TMP/out" "outside the lane: src/app.py" && ok "  ... and is named" || bad "  ... and is named"
exits "a decision record disqualifies" 1 bash -c "printf '.ai/decisions/ADR-0001-x.md\n' | python3 '$DOCS' verdict --repo '$P' --paths-from-stdin"
exits "a path that only starts like the layer disqualifies (.ai-other/)" 1 bash -c "printf '.ai-other/x.md\n' | python3 '$DOCS' verdict --repo '$P' --paths-from-stdin"
exits "an empty change never qualifies" 1 bash -c "printf '' | python3 '$DOCS' verdict --repo '$P' --paths-from-stdin"
exits "risk::high blocks it" 1 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin --labels risk::high < '$TMP/docs'"
exits "hold blocks it" 1 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin --labels hold < '$TMP/docs'"
exits "the guard fails a change that claims the lane with a code path" 1 bash -c "printf 'src/app.py\n' | python3 '$DOCS' guard --repo '$P' --paths-from-stdin --labels docs-only"
exits "the guard ignores a change that does not claim it" 0 bash -c "printf 'src/app.py\n' | python3 '$DOCS' guard --repo '$P' --paths-from-stdin"
printf '{"fast_lane": {"enabled": true, "blocking_labels": ["risk::high", "hold"], "protected": [".ai/20.PLAN.md"]}}\n' > "$P/.ai-workflow.json"
exits "a configured protected path disqualifies" 1 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"fast_lane": {"enabled": true, "bogus": 1}}\n' > "$P/.ai-workflow.json"
exits "an unknown fast_lane key is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
# session (S020.T005): the keys worktree.sh, repo-home.sh and doctor.sh read.
printf '{"fast_lane": {"enabled": true}, "session": {"gate": "tests/validate.sh", "home_exception": "S019.T035"}}\n' > "$P/.ai-workflow.json"
exits "a session section (gate, home_exception) is accepted" 0 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"session": {"gate": 1}}\n' > "$P/.ai-workflow.json"
exits "a session.gate that is not a string is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
# S019.T038: a gate may be a list of one-line commands; branch_tool is a name.
printf '{"fast_lane": {"enabled": true}, "session": {"gate": ["make lint", "pytest -q"], "branch_tool": "claude"}}\n' > "$P/.ai-workflow.json"
exits "a session.gate list of commands and a branch_tool are accepted" 0 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"session": {"gate": ["ok", ""]}}\n' > "$P/.ai-workflow.json"
exits "a session.gate list with an empty command is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"session": {"branch_tool": "a/b"}}\n' > "$P/.ai-workflow.json"
exits "a session.branch_tool that is not a name is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"session": {"bogus": 1}}\n' > "$P/.ai-workflow.json"
exits "an unknown session key is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
# plan MRs, from a real diff
printf '{"fast_lane": {"enabled": true}}\n' > "$P/.ai-workflow.json"
git -C "$P" init -q -b main && git -C "$P" config user.email t@t.invalid && git -C "$P" config user.name t
idx generate --repo "$P" >/dev/null; git -C "$P" add -A && git -C "$P" commit -qm base
git -C "$P" checkout -qb agent/plan
sed 's/S002.T002_Metrics/S002.T003_Alerts/' "$P/.ai/tasks/S002.T002_Metrics.md" > "$P/.ai/tasks/S002.T003_Alerts.md"
idx generate --repo "$P" >/dev/null; git -C "$P" add -A && git -C "$P" commit -qm plan
exits "an MR that adds a brief that is not done is a plan MR: excluded by default" 1 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD
has "$TMP/out" "a plan MR" && ok "  ... and says why" || bad "  ... and says why"
printf '{"fast_lane": {"enabled": true, "plan_mrs": "included"}}\n' > "$P/.ai-workflow.json"
exits "with plan_mrs included it qualifies" 0 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD
git -C "$P" checkout -q main && git -C "$P" checkout -qb agent/close
sed -i 's/^\*\*Status\*\*: not started/**Status**: completed/' "$P/.ai/tasks/S002.T002_Metrics.md"
printf '{"fast_lane": {"enabled": true}}\n' > "$P/.ai-workflow.json"
idx generate --repo "$P" >/dev/null; git -C "$P" add .ai && git -C "$P" commit -qm close
exits "a closing MR (edits a brief) qualifies under the default" 0 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD
# Parking a task (ADR-0073 clause 4): its handover lands as its own MR, off the
# default branch, so it never waits on an approval in a strict project.
git -C "$P" checkout -q main && git -C "$P" checkout -qb agent/park
mkdir -p "$P/.ai/sessions" && printf '# S002.T002 — Handover\n\n- Date: 2026-12-13\n' > "$P/.ai/sessions/S002.T002.md"
git -C "$P" add .ai && git -C "$P" commit -qm park
exits "a parking MR (only the handover file) qualifies" 0 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD
sed -i 's/^\*\*Status\*\*: not started/**Status**: blocked/' "$P/.ai/tasks/S002.T002_Metrics.md"
idx generate --repo "$P" >/dev/null; git -C "$P" add .ai && git -C "$P" commit -qm park-status
exits "a parking MR with the brief's Status line qualifies" 0 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD
mkdir -p "$P/src" && echo 'x = 1' > "$P/src/app.py" && git -C "$P" add src && git -C "$P" commit -qm code
exits "the handover beside code (the task's own branch) does not" 1 python3 "$DOCS" verdict --repo "$P" --base main --head HEAD

echo "== view mode: the summaries are shown, never committed (S019.T021)"
# show prints, block by block, exactly what generate writes between the markers
fresh
idx generate --repo "$P" >/dev/null
python3 - "$P" "$IDX" >"$TMP/eq" 2>&1 <<'PY' && ok "show prints what generate writes, block by block" || { bad "show prints what generate writes, block by block"; cat "$TMP/eq"; }
import re, subprocess, sys
repo, idx = sys.argv[1], sys.argv[2]
ids = ("plan-current-sprint", "plan-in-flight", "plan-recently-completed",
       "plan-attention", "roadmap-sprint-history", "last-updated")
text = open(repo + "/.ai/20.PLAN.md").read() + open(repo + "/.ai/30.ROADMAP.md").read()
for bid in ids:
    m = re.search(r"<!-- GENERATED:%s START -->(.*?)<!-- GENERATED:%s END -->" % (bid, bid), text, re.S)
    assert m, "no %s block in the generated fixture" % bid
    shown = subprocess.run([sys.executable, idx, "show", bid, "--repo", repo],
                           capture_output=True, text=True, check=True).stdout
    assert m.group(1).strip("\n") == shown.rstrip("\n"), (bid, m.group(1), shown)
PY
cp -R "$P" "$TMP/p0"; idx show --repo "$P" >/dev/null 2>&1
check "show writes nothing" diff -r "$P" "$TMP/p0"; rm -rf "$TMP/p0"
exits "show refuses an unknown block (exit 2)" 2 idx show plan-nothing --repo "$P"
python3 "$IDX" show --format json --repo "$P" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert set(d) >= {"plan-in-flight","roadmap-sprint-history"}' \
  && ok "show --format json prints every block" || bad "show --format json prints every block"

vfresh() { rm -rf "$TMP/v"; cp -R "$FIX/index-view" "$TMP/v"; V="$TMP/v"; }
vfresh
lacks "$V/.ai/20.PLAN.md" "GENERATED" && lacks "$V/.ai/30.ROADMAP.md" "GENERATED" \
  && ok "the view fixture carries no marker" || bad "the view fixture carries no marker"
exits "check passes a view project whose briefs are readable" 0 idx check --repo "$V"
cp "$V/.ai/tasks/S003.T001_Docs.md" "$TMP/docs.bak"
sed -i 's/^\*\*Status\*\*:.*/**Status**: someday/' "$V/.ai/tasks/S003.T001_Docs.md"
exits "check fails a brief with no readable status when no file has markers" 1 idx check --repo "$V"
cp "$TMP/docs.bak" "$V/.ai/tasks/S003.T001_Docs.md"
printf '**Summary**: %0170d\n' 0 > "$TMP/long"; sed -i "/^\*\*Depends on\*\*/r $TMP/long" "$V/.ai/tasks/S003.T001_Docs.md"
exits "check fails a summary over its length" 1 idx check --repo "$V"
cp "$TMP/docs.bak" "$V/.ai/tasks/S003.T001_Docs.md"
sed -i '/^\*\*Depends on\*\*/a **Owner attention**: whenever you like' "$V/.ai/tasks/S003.T001_Docs.md"
exits "check fails an unknown Owner attention word" 1 idx check --repo "$V"
cp "$TMP/docs.bak" "$V/.ai/tasks/S003.T001_Docs.md"

# the replay: two sprint-adding branches rebase onto each other with no conflict
newbrief() { # repo, sprint number, task name
  printf '# S%s.T001_%s\n\n**Status**: not started\n**Sprint**: `S%s_%s`\n**Created**: 2026-02-0%s\n**Updated**: 2026-02-0%s\n**Applies to**: fixture\n**Depends on**: none\n\n## Goal\n\nAdd %s.\n' \
    "$2" "$3" "$2" "$3" "${2: -1}" "${2: -1}" "$3" > "$1/.ai/tasks/S$2.T001_$3.md"
}
git -C "$V" init -q -b main && git -C "$V" config user.email t@t.invalid && git -C "$V" config user.name t
git -C "$V" add -A && git -C "$V" commit -qm base
git -C "$V" checkout -qb agent/a && newbrief "$V" 004 Search && git -C "$V" add -A && git -C "$V" commit -qm "a: plan S004"
git -C "$V" checkout -q main && git -C "$V" checkout -qb agent/b && newbrief "$V" 005 Export && git -C "$V" add -A && git -C "$V" commit -qm "b: plan S005"
git -C "$V" show --format= agent/b > "$TMP/b.before"
git -C "$V" rebase agent/a >/dev/null 2>&1
check "two sprint-adding branches rebase with no conflict" test -z "$(git -C "$V" diff --name-only --diff-filter=U)"
check "  ... and the rebase finished" test -z "$(git -C "$V" status --porcelain)"
git -C "$V" show --format= agent/b > "$TMP/b.after"
check "  ... and the second branch's own diff is identical before and after" cmp -s "$TMP/b.before" "$TMP/b.after"
python3 "$IDX" show roadmap-sprint-history --repo "$V" > "$TMP/hist"
has "$TMP/hist" 'S004_Search' && has "$TMP/hist" 'S005_Export' \
  && ok "  ... and show lists both new sprints" || bad "  ... and show lists both new sprints"
sed -i 's/^\*\*Status\*\*: not started/**Status**: in progress/' "$V/.ai/tasks/S005.T001_Export.md"
git -C "$V" commit -qam "b: start S005"
check "a commit that changes only a **Status** line changes one file" test "$(git -C "$V" show --name-only --format= HEAD | wc -l)" -eq 1
exits "  ... and check passes on it" 0 idx check --repo "$V"

# the same replay with committed blocks conflicts (the reason for the view)
fresh
git -C "$P" init -q -b main && git -C "$P" config user.email t@t.invalid && git -C "$P" config user.name t
idx generate --repo "$P" >/dev/null && git -C "$P" add -A && git -C "$P" commit -qm base
git -C "$P" checkout -qb agent/a && newbrief "$P" 004 Search && idx generate --repo "$P" >/dev/null && git -C "$P" add -A && git -C "$P" commit -qm a
git -C "$P" checkout -q main && git -C "$P" checkout -qb agent/b && newbrief "$P" 005 Export && idx generate --repo "$P" >/dev/null && git -C "$P" add -A && git -C "$P" commit -qm b
git -C "$P" rebase agent/a >/dev/null 2>&1
fails "with committed blocks the same two branches conflict" test -z "$(git -C "$P" diff --name-only --diff-filter=U)"
git -C "$P" rebase --abort >/dev/null 2>&1

# the dashboard builds the same sprint rows from a view project as a committed one
fresh; idx generate --repo "$P" >/dev/null; vfresh
python3 - "$SKILL/dashboard" "$P/.ai" "$V/.ai" >"$TMP/dv" 2>&1 <<'PY' && ok "pm_collect reads the same sprint rows in view mode" || { bad "pm_collect reads the same sprint rows in view mode"; cat "$TMP/dv"; }
import sys
sys.path.insert(0, sys.argv[1])
import pm_collect
a, b = pm_collect.parse_sprint_table(sys.argv[2]), pm_collect.parse_sprint_table(sys.argv[3])
assert a[0] and a == b, (a, b)
PY

# adopt --view: a hand-written plan and roadmap move to pointer lines, no markers
rm -rf "$TMP/hv"; cp -R "$FIX/index-handwritten" "$TMP/hv"; HV="$TMP/hv"
cp -R "$HV" "$TMP/hv0"
exits "adopt --view is a dry run by default" 0 idx adopt --view --repo "$HV"
check "  ... and changed nothing" diff -r "$HV" "$TMP/hv0"
exits "adopt --view --write" 0 idx adopt --view --write --repo "$HV"
lacks "$HV/.ai/20.PLAN.md" "GENERATED" && lacks "$HV/.ai/30.ROADMAP.md" "GENERATED" \
  && ok "  ... adds no marker" || bad "  ... adds no marker"
has "$HV/.ai/20.PLAN.md" 'ai_index.py show plan-in-flight' && ok "  ... points In flight at show" || bad "  ... points In flight at show"
has "$HV/.ai/20.PLAN.md" 'Nothing currently blocked.' && ok "  ... leaves an unlisted section (Blocked) alone" || bad "  ... leaves an unlisted section (Blocked) alone"
grep -q '^| `S0' "$HV/.ai/30.ROADMAP.md" && bad "  ... the roadmap keeps no sprint row" || ok "  ... the roadmap keeps no sprint row"
exits "a second adopt --view has nothing to do" 0 idx adopt --view --write --repo "$HV"
fresh; idx generate --repo "$P" >/dev/null
exits "adopt --view refuses a file with markers (exit 2)" 2 idx adopt --view --repo "$P"

# the pointer names the running script's path inside the repository (vendored copy)
rm -rf "$TMP/hw"; cp -R "$FIX/index-handwritten" "$TMP/hw"; HW="$TMP/hw"
VP="build/vendor/project-workflow/scripts/ai_index.py"
mkdir -p "$HW/$(dirname "$VP")" && cp "$IDX" "$HW/$VP"
python3 "$HW/$VP" adopt --view --write --repo "$HW" >/dev/null 2>&1
has "$HW/.ai/20.PLAN.md" "python3 $VP show plan-in-flight" && has "$HW/.ai/30.ROADMAP.md" "python3 $VP show roadmap-sprint-history" \
  && ok "a vendored script's own path is in the pointers" || bad "a vendored script's own path is in the pointers"
cp -R "$HW" "$TMP/hw0"
python3 "$HW/$VP" adopt --view --write --repo "$HW" >"$TMP/o2" 2>&1
check "a second run changes nothing" diff -r "$HW" "$TMP/hw0"
has "$TMP/o2" "nothing to adopt" && ok "  ... and says nothing to adopt" || bad "  ... and says nothing to adopt"
sed -i "s|python3 $VP show|python3 scripts/ai_index.py show|" "$HW/.ai/20.PLAN.md" "$HW/.ai/30.ROADMAP.md"
python3 "$HW/$VP" adopt --view --write --repo "$HW" >/dev/null 2>&1
has "$HW/.ai/20.PLAN.md" "python3 $VP show plan-in-flight" && has "$HW/.ai/30.ROADMAP.md" "python3 $VP show roadmap-sprint-history" \
  && lacks "$HW/.ai/20.PLAN.md" "python3 scripts/ai_index.py show" && ok "an old scripts/ai_index.py pointer is rewritten" \
  || bad "an old scripts/ai_index.py pointer is rewritten"

# a script outside the repository keeps valid pointers, whatever path they name
mkdir -p "$TMP/outside"; cp "$IDX" "$TMP/outside/ai_index.py"
cp -R "$HW" "$TMP/hw1"
python3 "$TMP/outside/ai_index.py" adopt --view --write --repo "$HW" >"$TMP/o3" 2>&1
check "a script outside the repo leaves vendored-path pointers unchanged" diff -r "$HW" "$TMP/hw1"
has "$TMP/o3" "nothing to adopt" && ok "  ... and says nothing to adopt" || bad "  ... and says nothing to adopt"

# a script at the repository root: its pointer is `ai_index.py`, and a second run is a no-op
rm -rf "$TMP/hr"; cp -R "$FIX/index-handwritten" "$TMP/hr"; HR="$TMP/hr"; cp "$IDX" "$HR/ai_index.py"
python3 "$HR/ai_index.py" adopt --view --write --repo "$HR" >/dev/null 2>&1
has "$HR/.ai/20.PLAN.md" 'python3 ai_index.py show plan-in-flight' && has "$HR/.ai/30.ROADMAP.md" 'python3 ai_index.py show roadmap-sprint-history' \
  && ok "a root-level script's pointer is ai_index.py" || bad "a root-level script's pointer is ai_index.py"
cp -R "$HR" "$TMP/hr0"
python3 "$HR/ai_index.py" adopt --view --write --repo "$HR" >"$TMP/o4" 2>&1
check "  ... a second run changes nothing" diff -r "$HR" "$TMP/hr0"
[ "$(grep -c 'show roadmap-sprint-history' "$HR/.ai/30.ROADMAP.md")" -eq 1 ] && ok "  ... one roadmap pointer" || bad "  ... one roadmap pointer"

echo "check-index.sh: $PASS passed, $FAIL FAILED"
[ "$FAIL" -eq 0 ]

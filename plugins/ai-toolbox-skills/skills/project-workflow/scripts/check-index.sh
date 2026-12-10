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
# WHAT IT DOES NOT PROVE: any project's real corpus (run `check` there), the CI
# snippets on a real runner, or a merge service's own copy of the path rule.
set -uo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
      GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE \
      GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM

HERE="$(cd "$(dirname "$0")" && pwd)"
SKILL="$(dirname "$HERE")"
IDX="$HERE/ai_index.py"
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
printf '{"fast_lane": {"enabled": true}}\n' > "$P/.ai-workflow.json"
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
printf '{"fast_lane": {"enabled": true, "protected": [".ai/20.PLAN.md"]}}\n' > "$P/.ai-workflow.json"
exits "a configured protected path disqualifies" 1 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
printf '{"fast_lane": {"enabled": true, "bogus": 1}}\n' > "$P/.ai-workflow.json"
exits "an unknown fast_lane key is refused" 2 bash -c "python3 '$DOCS' verdict --repo '$P' --paths-from-stdin < '$TMP/docs'"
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

echo "check-index.sh: $PASS passed, $FAIL FAILED"
[ "$FAIL" -eq 0 ]

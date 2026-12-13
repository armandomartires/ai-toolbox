#!/usr/bin/env bash
# Prove update-templates.sh (S020.T010, ADR-0075): per managed template it
# compares the locked hash (base), the project's file (local) and the release
# (new); updates an unedited file, keeps a local change, writes a conflict
# beside the file as <file>.new and exits 1, adopts a project with no lock by
# hash, adds a new template only where its folder already holds one, never
# touches a project-owned file, never deletes, and `--check` writes nothing.
#
# Hermetic: mktemp projects and a mktemp "release" (UPDATE_TEMPLATES_SRC,
# UPDATE_TEMPLATES_HASHES). ai-toolbox's tests/validate.sh runs it.
# WHAT IT DOES NOT PROVE: that a merged conflict is a good merge.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
UT="$HERE/update-templates.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0; cases=0
check() {  # check <name> <status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}
has() { [[ "$1" == *"$2"* ]]; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
snap() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 sha256sum); }

# The release: a templates/ folder and its released-hashes list.
REL="$T/rel"; HASHES="$T/hashes.txt"
export UPDATE_TEMPLATES_SRC="$REL" UPDATE_TEMPLATES_HASHES="$HASHES"
release() {  # release <file> <content>: change the release and record its hash
  mkdir -p "$(dirname "$REL/$1")"; printf '%s\n' "$2" > "$REL/$1"
  printf '%s  %s\n' "$(sha "$REL/$1")" "$1" >> "$HASHES"
}
release 00.CONVENTIONS.md "conventions v1"
release reference/a.md "a v1"
release reference/b.md "b v1"
release tasks/0000_TEMPLATE.md "task template v1"
release 20.PLAN.md "plan template v1"
release 10.CURRENT_STATE.md "state template v1"
mkdir -p "$REL/forge" && echo "forge plan" > "$REL/forge/20.PLAN.md"

# A project scaffolded from release 1: managed files plus project-owned ones.
P="$T/p"; mkdir -p "$P/.ai/reference" "$P/.ai/tasks" "$P/.ai/reviews"
for f in 00.CONVENTIONS.md reference/a.md reference/b.md tasks/0000_TEMPLATE.md; do cp "$REL/$f" "$P/.ai/$f"; done
echo "our plan" > "$P/.ai/20.PLAN.md"; echo "our state" > "$P/.ai/10.CURRENT_STATE.md"
echo "a brief" > "$P/.ai/reviews/S001.T001.md"
L="$P/.ai/.templates.lock"
run() { out="$(bash "$UT" --into "$P" "$@" 2>&1)"; rc=$?; }

before="$(snap "$P")"; run --check
check "U1 no lock: --check exits 1 and says the lock is to record" "$([ "$rc" -eq 1 ] && has "$out" 'lock' && [ ! -e "$L" ]; echo $?)" "rc=$rc $out"
check "U1 --check wrote nothing" "$([ "$(snap "$P")" = "$before" ]; echo $?)"
run --write
check "U1 --write records a lock line per managed file, and no project-owned one" \
  "$([ "$rc" -eq 0 ] && [ "$(grep -cE '^[0-9a-f]{64}  ' "$L")" = 4 ] && grep -q '  reference/a.md$' "$L" && grep -q '  tasks/0000_TEMPLATE.md$' "$L" && ! grep -qE 'PLAN|CURRENT_STATE|forge' "$L" && grep -q '^skill-version ' "$L"; echo $?)" "rc=$rc $out $(cat "$L" 2>&1)"
run --check
check "U1 then --check is current (exit 0)" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"

release reference/a.md "a v2"
before="$(snap "$P")"; run --check
check "U2 unedited and behind: --check exits 1 naming it, changes nothing" "$([ "$rc" -eq 1 ] && has "$out" 'reference/a.md' && [ "$(snap "$P")" = "$before" ]; echo $?)" "rc=$rc $out"
run --write
check "U2 --write updates it and its lock line" "$([ "$rc" -eq 0 ] && [ "$(cat "$P/.ai/reference/a.md")" = 'a v2' ] && grep -q "^$(sha "$REL/reference/a.md")  reference/a.md$" "$L"; echo $?)" "rc=$rc $out"

echo "b edited here" > "$P/.ai/reference/b.md"
run --check
check "U3 edited and current: a local change, kept, exit 0" "$([ "$rc" -eq 0 ] && has "$out" 'reference/b.md' && has "$out" 'local change'; echo $?)" "rc=$rc $out"

release reference/b.md "b v2"
before="$(snap "$P")"; run --check
check "U4 edited and behind: --check reports a conflict, exit 1, writes nothing" "$([ "$rc" -eq 1 ] && has "$out" 'conflict' && has "$out" 'reference/b.md' && [ "$(snap "$P")" = "$before" ]; echo $?)" "rc=$rc $out"
lockb="$(grep '  reference/b.md$' "$L")"; run --write
check "U4 --write keeps the file, writes <file>.new, keeps the lock line, exits 1" \
  "$([ "$rc" -eq 1 ] && [ "$(cat "$P/.ai/reference/b.md")" = 'b edited here' ] && [ "$(cat "$P/.ai/reference/b.md.new")" = 'b v2' ] && [ "$(grep '  reference/b.md$' "$L")" = "$lockb" ]; echo $?)" "rc=$rc $out"
printf 'b edited here\nb v2\n' > "$P/.ai/reference/b.md"
run --write --accept reference/b.md
check "U5 --accept records the merge: the new version becomes its base" "$([ "$rc" -eq 0 ] && grep -q "^$(sha "$REL/reference/b.md")  reference/b.md$" "$L" && [ -e "$P/.ai/reference/b.md.new" ]; echo $?)" "rc=$rc $out"
run --check
check "U5 then --check is current" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"

release reference/c.md "c v1"; release reviews/0000_TEMPLATE.md "review template v1"
release 20.PLAN.md "plan template v2"
run --write
check "U6 a new template is added where its folder holds one, not elsewhere" "$([ "$rc" -eq 0 ] && [ "$(cat "$P/.ai/reference/c.md")" = 'c v1' ] && grep -q '  reference/c.md$' "$L" && [ ! -e "$P/.ai/reviews/0000_TEMPLATE.md" ]; echo $?)" "rc=$rc $out"
check "U7 project-owned files are never touched" "$([ "$(cat "$P/.ai/20.PLAN.md")" = 'our plan' ] && [ "$(cat "$P/.ai/10.CURRENT_STATE.md")" = 'our state' ] && [ ! -e "$P/.ai/forge" ]; echo $?)"

rm -f "$P/.ai/reference/c.md"; n="$(find "$P" -type f | wc -l)"; run --write
check "U8 a file deleted here stays deleted while the release is unchanged; nothing deleted" "$([ "$rc" -eq 0 ] && [ ! -e "$P/.ai/reference/c.md" ] && has "$out" 'deleted' && [ "$(find "$P" -type f | wc -l)" = "$n" ]; echo $?)" "rc=$rc $out"

# A project from before the lock, under a declared root: adopted by hash.
Q="$T/q"; mkdir -p "$Q/gov/reference"; printf '{"root": "gov"}\n' > "$Q/.ai-layout.json"
printf '%s\n' "a v1" > "$Q/gov/reference/a.md"          # an older release: unedited
printf '%s\n' "b of our own" > "$Q/gov/reference/b.md"   # no release had it: a conflict
cp "$REL/00.CONVENTIONS.md" "$Q/gov/00.CONVENTIONS.md"   # current
out="$(bash "$UT" --into "$Q" --write 2>&1)"; rc=$?
check "U9 no lock, root from .ai-layout.json: an older release is updated, an unknown one is a conflict" \
  "$([ "$rc" -eq 1 ] && [ "$(cat "$Q/gov/reference/a.md")" = 'a v2' ] && [ "$(cat "$Q/gov/reference/b.md")" = 'b of our own' ] && [ -f "$Q/gov/reference/b.md.new" ] && grep -q '  reference/a.md$' "$Q/gov/.templates.lock" && ! grep -q '  reference/b.md$' "$Q/gov/.templates.lock"; echo $?)" "rc=$rc $out"

# --record, the scaffolds' step: lock lines for the files equal to the release only.
S2="$T/s"; mkdir -p "$S2/.ai/reference"; cp "$REL/00.CONVENTIONS.md" "$S2/.ai/"; echo "a old" > "$S2/.ai/reference/a.md"
before="$(cat "$S2/.ai/reference/a.md")"; out="$(bash "$UT" --into "$S2" --record 2>&1)"; rc=$?
check "U12 --record locks the current files only and changes none" "$([ "$rc" -eq 0 ] && grep -q '  00.CONVENTIONS.md$' "$S2/.ai/.templates.lock" && ! grep -q 'reference/a.md' "$S2/.ai/.templates.lock" && [ "$(cat "$S2/.ai/reference/a.md")" = "$before" ]; echo $?)" "rc=$rc $out"

# A project with no reference/ (an older layout) gets it; still no stubs.
V="$T/v"; mkdir -p "$V/.ai/tasks"; cp "$REL/00.CONVENTIONS.md" "$V/.ai/"
out="$(bash "$UT" --into "$V" --write 2>&1)"; rc=$?
check "U13 a missing reference/ is added whole; an empty template is not" "$([ "$rc" -eq 0 ] && [ -f "$V/.ai/reference/a.md" ] && [ -f "$V/.ai/reference/c.md" ] && [ ! -e "$V/.ai/tasks/0000_TEMPLATE.md" ]; echo $?)" "rc=$rc $out"

out="$(bash "$UT" --into "$T/none" --check 2>&1)"; rc=$?
check "U10 no planning root: refused, exit 2" "$([ "$rc" -eq 2 ]; echo $?)" "rc=$rc $out"
out="$(bash "$UT" --bogus 2>&1)"; rc=$?
check "U10 a bad argument: usage, exit 64" "$([ "$rc" -eq 64 ]; echo $?)" "rc=$rc $out"

# The real release: every managed template's current hash is in the list, so
# a project on this release is adopted as unedited.
out="$(env -u UPDATE_TEMPLATES_SRC -u UPDATE_TEMPLATES_HASHES bash "$UT" --verify-hashes 2>&1)"; rc=$?
check "U11 the released-hashes list holds every managed template's current hash" "$([ "$rc" -eq 0 ]; echo $?)" "rc=$rc $out"

echo "check-update-templates.sh: $cases cases, $fails failed"
[ "$fails" -eq 0 ]

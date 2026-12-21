#!/usr/bin/env bash
# Prove brief_cost.py and the close-time note (S019.T068, ADR-0078): a
# session's Cost and Agents lines, as agent-watch's cost tool answers them,
# land on a brief where pm_briefs reads them back; a second session's are
# summed into one line (models merged, `+` and `tok unpriced` kept, the newest
# price date); the same session again replaces its record; an unreadable line
# is refused and the brief left alone; and check-artifact.sh passes a
# completed brief without the lines, saying "no cost recorded".
#
# Hermetic: mktemp files, no git. ai-toolbox's tests/validate.sh runs it.
# WHAT IT DOES NOT PROVE: that agent-watch's figures are right (its own test
# kit), or that an agent calls the tool at a session's end.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BC="$HERE/brief_cost.py"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0; cases=0
check() {  # check <name> <status> [detail]
  cases=$((cases + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else echo "FAIL $1${3:+ -- $3}"; fails=$((fails + 1)); fi
}

brief() {  # brief <path> <status>: a minimal brief in the task schema's shape
  cat > "$1" <<EOF
# S001.T001_Fixture

**Status**: $2
**Sprint**: \`S001_Fixture\`
**Created**: 2026-12-20
**Updated**: 2026-12-20
**Applies to**: a.py
**Depends on**: none
**Summary**: A fixture.

## Goal

A fixture.

## Inputs

| Artifact | Expected state |
|---|---|
| a.py | present |

## Plan

1. Do it.

## Acceptance criteria

- [x] Done.

## Verification

1. Test suite: \`make test\` → \`ok\`

## Outputs / handover

| Artifact | End state |
|---|---|
| a.py | changed |

Next: none.
EOF
}

# What `pm_briefs` reads from a brief: the parsed Cost and Agents, or why not.
read_back() {  # read_back <brief> -> prints JSON {cost, agents} or exits 1
  python3 - "$1" "$HERE/../dashboard" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[2])
import pm_briefs as B
text = open(sys.argv[1], encoding="utf-8").read()
cost, why = B.parse_cost(B.cost_field(text))
agents, why2 = B.parse_agents(B.agents_field(text))
if cost is None or agents is None:
    sys.exit("unreadable: %s / %s" % (why, why2))
print(json.dumps({"cost": cost, "agents": agents}, sort_keys=True))
PY
}

ONE='**Cost**: $4.10 est. · 1.2M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 · list prices 2026-12-11
**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.2M tok · $2.40 · sonnet-5-5 · 3m46s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s
Session: sess-A'
TWO='**Cost**: $0.51+ est. · 300k tok · haiku-5-5 $0.01+ · sonnet-5-5 $0.50 · 40k tok unpriced · list prices 2026-12-18
**Agents**: reviewer 1 run · 1 failed · 100k tok · $— · opus-5-5 · 50s; Explore 1 run · 1 ok · 10k tok · $0.02 · haiku-5-5 · 20s
Session: sess-B'

mkdir "$T/one" "$T/pasted" "$T/bullets" "$T/none"
B1="$T/one/S001.T001_One.md"; brief "$B1" completed
out="$(printf '%s\n' "$ONE" | python3 "$BC" record "$B1" 2>&1)"; rc=$?
check "C1 the tool's answer is recorded" "$rc" "$out"
got="$(read_back "$B1" 2>&1)"; rc=$?
check "C1 pm_briefs reads both lines back" "$rc" "$got"
check "C1 the Cost line is the session's, unchanged" \
  "$(grep -qxF '**Cost**: $4.10 est. · 1.2M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 · list prices 2026-12-11' "$B1"; echo $?)" "$(cat "$B1")"
check "C1 the Agents line is the session's, unchanged" \
  "$(grep -qxF '**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.2M tok · $2.40 · sonnet-5-5 · 3m46s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s' "$B1"; echo $?)"
check "C1 the lines sit under Summary, one record under them" \
  "$(sed -n '10,13p' "$B1" | grep -c '^\*\*Cost\*\*:\|^\*\*Agents\*\*:\|^<!-- cost session sess-A: ' | grep -qx 3; echo $?)" "$(sed -n '9,14p' "$B1")"
out="$(bash "$HERE/check-artifact.sh" "$B1" 2>&1)"; rc=$?
check "C1 the brief still matches its schema, with no note" "$([ "$rc" -eq 0 ] && [[ "$out" != *note:* ]]; echo $?)" "$out"

out="$(printf '%s\n' "$TWO" | python3 "$BC" record "$B1" 2>&1)"; rc=$?
check "C2 a second session is recorded" "$rc" "$out"
check "C2 one Cost line, the sum: models merged, + and tok unpriced kept, newest date" \
  "$(grep -c '^\*\*Cost\*\*:' "$B1" | grep -qx 1 && grep -qxF '**Cost**: $4.61+ est. · 1.5M tok · opus-5-5 $2.90 · sonnet-5-5 $1.70 · haiku-5-5 $0.01+ · 40k tok unpriced · list prices 2026-12-18' "$B1"; echo $?)" "$(grep '^\*\*Cost' "$B1")"
check "C2 one Agents line, summed per type" \
  "$(grep -qxF '**Agents**: reviewer 3 runs · 1 ok 1 partial 1 failed · 1.3M tok · $2.40+ · sonnet-5-5 ×2, opus-5-5 ×1 · 4m36s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s; Explore 1 run · 1 ok · 10k tok · $0.02 · haiku-5-5 · 20s' "$B1"; echo $?)" "$(grep '^\*\*Agents' "$B1")"
got="$(read_back "$B1" 2>&1)"; rc=$?
check "C2 pm_briefs reads the sum" "$([ "$rc" -eq 0 ] && python3 -c '
import json,sys; c=json.loads(sys.argv[1])["cost"]
assert (c["usd"], c["lower_bound"], c["unpriced_tokens"], c["price_date"]) == (4.61, True, 40000, "2026-12-18"), c' "$got"; echo $?)" "$got"
check "C2 different price tables are said" "$([[ "$out" == *"different tables (2026-12-11, 2026-12-18)"* ]]; echo $?)" "$out"

cp "$B1" "$T/before"
out="$(printf '%s\n' "$TWO" | python3 "$BC" record "$B1" 2>&1)"; rc=$?
check "C3 the same session again replaces its record: the brief is unchanged" \
  "$([ "$rc" -eq 0 ] && [[ "$out" == replaced* ]] && cmp -s "$B1" "$T/before"; echo $?)" "$out"
BIGGER="${TWO/\$0.51+ est. · 300k tok · haiku-5-5 \$0.01+ · sonnet-5-5 \$0.50/\$1.01+ est. · 400k tok · haiku-5-5 \$0.01+ · sonnet-5-5 \$1.00}"
printf '%s\n' "$BIGGER" | python3 "$BC" record "$B1" >/dev/null 2>&1
check "C3 a session's later figures replace its earlier ones, never add to them" \
  "$(grep -qF '**Cost**: $5.11+ est. · 1.6M tok · opus-5-5 $2.90 · sonnet-5-5 $2.20 · haiku-5-5 $0.01+' "$B1" && [ "$(grep -c '^<!-- cost session' "$B1")" -eq 2 ]; echo $?)" "$(grep 'Cost\|cost session' "$B1")"

cp "$B1" "$T/before"
for bad in '**Cost**: $4,10 est. · 1M tok · opus-5-5 $4.10 · list prices 2026-12-11
**Agents**: none
Session: sess-C' '**Agents**: none
Session: sess-C' '**Cost**: $1.00 est. · 1M tok · opus-5-5 $1.00 · list prices 2026-12-11
**Agents**: reviewer 2 runs · 1 ok · 1M tok · $1.00 · opus-5-5 · 1m
Session: sess-C'; do
  out="$(printf '%s\n' "$bad" | python3 "$BC" record "$B1" 2>&1)"; rc=$?
  check "C4 refused, brief untouched: ${bad%%$'\n'*}" "$([ "$rc" -eq 1 ] && cmp -s "$B1" "$T/before"; echo $?)" "rc=$rc $out"
done
out="$(printf '%s\n' "${ONE%%Session:*}" | python3 "$BC" record "$B1" 2>&1)"; rc=$?
check "C4 no session id is a usage error" "$([ "$rc" -eq 2 ] && cmp -s "$B1" "$T/before"; echo $?)" "rc=$rc $out"

B2="$T/pasted/S001.T001_Pasted.md"; brief "$B2" completed
sed -i 's/^\*\*Summary\*\*: A fixture\.$/&\n**Cost**: $1.00 est. · 100k tok · opus-5-5 $1.00 · list prices 2026-12-11\n**Agents**: none/' "$B2"
printf '%s\n' "$TWO" | python3 "$BC" record "$B2" >/dev/null 2>&1
check "C5 a line pasted by hand is kept as the record 'earlier' and summed" \
  "$(grep -qxF '**Cost**: $1.51+ est. · 400k tok · opus-5-5 $1.00 · sonnet-5-5 $0.50 · haiku-5-5 $0.01+ · 40k tok unpriced · list prices 2026-12-18' "$B2" && grep -q '^<!-- cost session earlier: ' "$B2"; echo $?)" "$(grep 'Cost\|cost session' "$B2")"

B3="$T/bullets/TASK-0001.md"
printf '# TASK-0001\n\n## Status\n\n- Status: done\n- Owner: me\n\n## Goal\n\nA fixture.\n' > "$B3"
printf '%s\n' "$ONE" | python3 "$BC" record "$B3" >/dev/null 2>&1
got="$(read_back "$B3" 2>&1)"; rc=$?
check "C6 the bullet layout gets - Cost: and - Agents: under - Status:, read back" \
  "$([ "$rc" -eq 0 ] && sed -n '6p' "$B3" | grep -q '^- Cost: \$4.10 est\.'; echo $?)" "$(cat "$B3") $got"

# One session closing two tasks (session-rules.md, rule 2): its figures at
# the second close cover both, so the first brief's share is taken off.
mkdir "$T/tasks"; F1="$T/tasks/S001.T001_First.md"; F2="$T/tasks/S001.T002_Second.md"
brief "$F1" completed; brief "$F2" completed
printf '%s\n' "$ONE" | python3 "$BC" record "$F1" >/dev/null 2>&1
LATER='**Cost**: $5.10 est. · 1.5M tok · opus-5-5 $3.40 · sonnet-5-5 $1.70 · list prices 2026-12-11
**Agents**: reviewer 3 runs · 2 ok 1 partial · 1.4M tok · $2.90 · sonnet-5-5 · 4m46s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s
Session: sess-A'
out="$(printf '%s\n' "$LATER" | python3 "$BC" record "$F2" 2>&1)"; rc=$?
check "C7 one session, two tasks: the second brief gets the session's figures less the first's" \
  "$([ "$rc" -eq 0 ] && grep -qxF '**Cost**: $1.00 est. · 300k tok · opus-5-5 $0.50 · sonnet-5-5 $0.50 · list prices 2026-12-11' "$F2" \
     && grep -qxF '**Agents**: reviewer 1 run · 1 ok · 200k tok · $0.50 · sonnet-5-5 · 1m00s' "$F2"; echo $?)" "$out $(grep 'Cost\|Agents' "$F2")"
check "C7 and says so" "$([[ "$out" == *"less what it recorded on S001.T001_First.md"* ]]; echo $?)" "$out"
cp "$F2" "$T/before"
printf '%s\n' "$LATER" | python3 "$BC" record "$F2" >/dev/null 2>&1
check "C7 recording the second again changes nothing" "$(cmp -s "$F2" "$T/before"; echo $?)"
SHRUNK="${LATER/\$5.10 est. · 1.5M tok · opus-5-5 \$3.40 · sonnet-5-5 \$1.70/\$1.00 est. · 1.5M tok · opus-5-5 \$0.50 · sonnet-5-5 \$0.50}"
out="$(printf '%s\n' "$SHRUNK" | python3 "$BC" record "$T/tasks/S001.T002_Second.md" 2>&1)"; rc=$?
check "C7 figures smaller than the session already recorded are refused" "$([ "$rc" -eq 1 ] && cmp -s "$F2" "$T/before"; echo $?)" "rc=$rc $out"

mkdir "$T/cent"; B5="$T/cent/S001.T001_Cent.md"; brief "$B5" completed
out="$(printf '%s\n' '**Cost**: $0.40 est. · 120k tok · sonnet-5-5 $0.40 · haiku-5-5 <$0.01 · list prices 2026-12-11' \
  '**Agents**: Explore 1 run · 1 ok · 2k tok · <$0.01 · haiku-5-5 · 4s' 'Session: sess-C' | python3 "$BC" record "$B5" 2>&1)"; rc=$?
check "C9 agent-watch's <\$0.01 is recorded as \$0.00, its cent rounding, and reads back" \
  "$([ "$rc" -eq 0 ] && grep -qxF '**Cost**: $0.40 est. · 120k tok · sonnet-5-5 $0.40 · haiku-5-5 $0.00 · list prices 2026-12-11' "$B5" && read_back "$B5" >/dev/null; echo $?)" "rc=$rc $out"

B4="$T/none/S001.T001_None.md"; brief "$B4" completed
out="$(bash "$HERE/check-artifact.sh" "$B4" 2>&1)"; rc=$?
check "C8 a completed brief without the lines passes, saying 'no cost recorded'" \
  "$([ "$rc" -eq 0 ] && [[ "$out" == *"note: no cost recorded"* ]]; echo $?)" "rc=$rc $out"
brief "$T/none/S001.T002_Open.md" "in progress"
out="$(bash "$HERE/check-artifact.sh" "$T/none/S001.T002_Open.md" 2>&1)"
check "C8 a brief still in progress gets no note" "$([[ "$out" != *note:* ]]; echo $?)" "$out"
out="$(ARTIFACTS="$B4" SCHEMA="$HERE/../schemas/task.md" python3 "$HERE/artifact_lib.py" check-many 2>&1)"; rc=$?
check "C8 the gate's many-artifact mode says nothing of it" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)" "$out"

echo "check-brief-cost.sh: $((cases - fails))/$cases passed"
[ "$fails" -eq 0 ]

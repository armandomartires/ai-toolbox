#!/usr/bin/env bash
# Prove the dashboard reader still reads a sprint-brief layout.
#
# WHY A FIXTURE AND NOT THIS REPOSITORY. ai-toolbox's own .ai/ is
# numbered-task-shaped (TASK-####), so running the reader against it exercises
# exactly one of the two layouts it supports -- and every defect specific to the
# other one is invisible. The fixture under fixtures/dashboard/ is
# sprint-brief-shaped (S###.T###).
#
# IT HAS NOW EARNED ITS PLACE TWICE. Writing it for TASK-0122 found three
# defects in that generator. Re-pointing it at the vendored one for TASK-0125
# found three more, in a generator that was already passing every check in its
# own repository:
#
#   1. The fixture parsed to ZERO tasks. Its briefs are named
#      `S001.T001_Name.md`; the reader required `S001_Sprint.T001_Name.md`, the
#      spelling its author's own repository happens to use. A reader that
#      accepts one project's spelling works in exactly one project.
#   2. Every pending task reported "no lane assigned in LANES". That reader's
#      home repository owns an execution-lane table keyed by ITS task ids, and
#      it was being applied to a foreign corpus -- so `--check` would have
#      failed for every consumer of this skill, over a policy they do not have.
#   3. Hand-recorded `**Created**`/`**Updated**` fields were ignored in favour
#      of git and then the filesystem mtime. This fixture carries real dates and
#      produced none, so its per-sprint burn-down had no window at all.
#
# It is also the only place an OPEN sprint is exercised -- no sprint is open in
# this repository -- and the only place a FULLY ESTIMATED corpus is exercised:
# every brief here carries `**Points**`, so `units.primary` flips to "points", a
# branch this repository can never reach because nothing in it is estimated.
#
# WHAT THIS PROVES: that the reader extracts the identifiers, dates, statuses,
# estimates and sprint records a sprint-brief layout actually contains, and that
# the figures derived from them come out at known values.
# WHAT IT DOES NOT PROVE: anything about the HTML, the charts, the themes or the
# stylesheet -- those need a browser, and this deliberately needs nothing but
# python3. Nor anything about the numbered-task layout, which this repository's
# own .ai/ covers by being one.
#
# Nothing in this repository runs this script automatically. It is NOT part of
# tests/validate.sh and does not belong there: the mandatory gate is hermetic
# and this is a component check its author runs. Invoke it by hand.
#
#   check-dashboard.sh            # assert against fixtures/dashboard
#   check-dashboard.sh --print    # dump what the reader saw, for diffing
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SKILL="$(dirname "$HERE")"

command -v python3 >/dev/null 2>&1 || {
  echo "check-dashboard.sh: MISSING prerequisite: python3" >&2; exit 1; }

MODE="${1:-}"

SKILL="$SKILL" MODE="$MODE" python3 - <<'PY'
import os
import sys

skill = os.environ["SKILL"]
sys.path.insert(0, os.path.join(skill, "dashboard"))
import pm_dashboard as D

root = os.path.join(skill, "fixtures", "dashboard")
if not os.path.isdir(root):
    sys.exit("check-dashboard.sh: missing fixture at %s" % root)

# No git: the fixture is not a repository, and the reader must not need one.
payload = D.build_payload(root, use_git=False)
tasks = {t["id"]: t for t in payload["tasks"]}
sprints = {s["id"]: s for s in payload["sprints"]}
metrics = payload["metrics"]

if os.environ.get("MODE") == "--print":
    import json
    json.dump({
        "tasks": sorted(tasks),
        "sprints": {k: {"state": v["state"], "label": v["label"],
                        "task_count": v["task_count"], "done_count": v["done_count"],
                        "points_total": v["points_total"]}
                    for k, v in sprints.items()},
        "units": payload["units"],
        "phases": [(p["number"], p["state"], p["date"]) for p in payload["phases"]],
        "totals": metrics["totals"],
        "defects": payload["defects"],
    }, sys.stdout, indent=1, sort_keys=True)
    sys.exit(0)

fail = []
checks = 0


def eq(label, got, want):
    global checks
    checks += 1
    if got != want:
        fail.append("%s: got %r, want %r" % (label, got, want))


def has(label, container, key):
    global checks
    checks += 1
    if key not in container:
        fail.append("%s: %r missing from %s" % (label, key, sorted(container)))


def at(container, key):
    """Look up, reporting a miss as a mismatch instead of a traceback.

    A checker that dies with a KeyError still fails, but it reports the line it
    crashed on rather than the assertion that broke -- the wrong end of the
    problem for whoever has to fix it.
    """
    if key not in container:
        fail.append("missing entry %r; saw %s" % (key, sorted(container)))
        return {}
    return container[key]


# 1. The fixture parses at all -- it did not, until the reader stopped
#    requiring a sprint name in the filename.
eq("every brief is read", len(tasks), 5)
has("a brief with no sprint name in its filename is read", tasks, "S001.T001")
eq("no id carries an extension", [i for i in tasks if i.endswith(".md")], [])

# 2. No defect is invented against a foreign corpus.
eq("a foreign corpus raises no lane defects", payload["defects"], [])

# 3. A sprint with no recorded name is labelled by id alone, with no dangling
#    separator.
eq("sprint label omits an unrecorded name", at(sprints, "S001").get("label"), "S001")

# 4. Both sprint states, including the open one this repository cannot show.
eq("the closed sprint is detected", at(sprints, "S001").get("state"), "closed")
eq("the open sprint is detected", at(sprints, "S002").get("state"), "active")
eq("velocity has a row per sprint", len(metrics["velocity"]), 2)

# 5. Hand-recorded dates are used, so the per-sprint burn has a real window.
eq("both sprints have a burn series", sorted(metrics["sprint_burn"]), ["S001", "S002"])
eq("the burn window is more than one point",
   len(metrics["sprint_burn"].get("S002") or []) > 1, True)
eq("a Created field dates the brief",
   at(tasks, "S002.T001").get("created_at_source"), "created_field")

# 6. Declared estimates, and the fully-estimated branch.
eq("declared points are read", at(tasks, "S002.T003").get("points"), 13)
eq("points coverage is complete", payload["units"]["points_coverage"], 1.0)
eq("a fully estimated corpus counts points", payload["units"]["primary"], "points")
eq("points total is summed", payload["units"]["points_total"], 31)
eq("committed points per sprint", at(sprints, "S002").get("points_total"), 23)

# 7. Membership and counts.
eq("S001 holds two briefs", at(sprints, "S001").get("task_count"), 2)
eq("S001 is fully delivered", at(sprints, "S001").get("done_count"), 2)
eq("S002 holds three briefs", at(sprints, "S002").get("task_count"), 3)
eq("S002 has one delivered", at(sprints, "S002").get("done_count"), 1)
eq("closed tasks", metrics["totals"]["done"], 3)

# 8. The status vocabulary of this layout.
eq("completed -> done", at(tasks, "S001.T001").get("state"), "done")
eq("in progress -> in_progress",
   at(tasks, "S002.T002").get("workflow_state"), "in_progress")
eq("not started -> not_started",
   at(tasks, "S002.T003").get("workflow_state"), "not_started")

# 9. The other artifact families, read from the same root.
eq("ad-hoc items are read", len(payload["adhoc"]), 3)
eq("the ad-hoc list also fills the backlog key", len(payload["backlog"]), 3)
eq("an ad-hoc list grades nothing",
   sorted({b["priority"] for b in payload["backlog"]}), ["unrated"])
eq("roadmap phases are read", len(payload["phases"]), 3)
eq("an undated phase stays open",
   [(p["state"], p["date"] is None) for p in payload["phases"]],
   [("done", False), ("done", False), ("open", True)])
eq("decisions are read", len(payload["decisions"]), 1)
eq("reviews are read", len(payload["reviews"]), 1)

# 10. The payload satisfies its own schema, and --no-git says so out loud.
eq("the payload passes its own validator", D.validate(payload), [])
eq("schema version", payload["schema_version"], 2)
eq("the corpus shape is detected", payload["project"]["corpus_shape"], "sprint_brief")
eq("git is reported unavailable", payload["project"]["git_available"], False)
eq("the --no-git degradation is stated, not silent",
   any("--no-git" in n for n in payload["provenance"]["notes"]), True)

# 11. Estimated cost (ADR-0070): the bold line, a malformed line, none. The
#     bullet form is in the converted fixture below.
cost = at(tasks, "S001.T001").get("cost") or {}
eq("a bold Cost line gives its total", cost.get("usd"), 4.10)
eq("a Cost line gives its tokens", cost.get("tokens"), 1240000)
eq("a Cost line gives each model, largest first",
   [(m.get("model"), m.get("usd")) for m in cost.get("models", [])],
   [("opus-5-5", 2.90), ("sonnet-5-5", 1.20)])
eq("a Cost line gives its price date", cost.get("price_date"), "2026-11-03")
eq("a recorded line says so", at(tasks, "S001.T001").get("cost_status"), "recorded")
eq("a malformed line yields no figure", at(tasks, "S001.T002").get("cost"), None)
eq("a malformed line is marked", at(tasks, "S001.T002").get("cost_status"), "malformed")
eq("a malformed line is one advisory naming the brief",
   len([a for a in payload["advisories"] if "S001.T002" in a and "Cost" in a]), 1)
eq("a malformed line is no defect", payload["defects"], [])
eq("no line is unknown, not zero", at(tasks, "S002.T001").get("cost"), None)
eq("no line is marked none", at(tasks, "S002.T001").get("cost_status"), "none")
eq("k tokens read", (at(tasks, "S002.T002").get("cost") or {}).get("tokens"), 310000)
uc = payload["units"].get("cost") or {}
eq("total est. cost sums recorded lines only", uc.get("usd_total"), 4.95)
eq("total tokens", uc.get("tokens_total"), 1550000)
eq("tasks with a cost, an empty session included", uc.get("recorded"), 3)
eq("closed tasks without a usable cost", uc.get("closed_without"), 2)
eq("cost by model, largest first",
   [(m.get("model"), m.get("usd")) for m in uc.get("by_model", [])],
   [("opus-5-5", 2.90), ("sonnet-5-5", 2.05)])
eq("price dates seen", uc.get("price_dates"), ["2026-11-03", "2026-12-11"])
eq("no unpriced tokens here, so no lower bound", uc.get("lower_bound"), False)
eq("cost per sprint", at(sprints, "S001").get("cost_usd"), 4.10)
eq("a sprint's closed tasks without a cost", at(sprints, "S001").get("cost_closed_without"), 1)
eq("a sprint with one costed task", at(sprints, "S002").get("cost_usd"), 0.85)
eq("velocity rows carry the sprint's cost",
   [v.get("cost_usd") for v in metrics["velocity"]], [4.10, 0.85])

eq("prose and fenced look-alikes give no Cost line", at(tasks, "S002.T001").get("cost_status"), "none")
eq("prose and fenced look-alikes give no Agents line", at(tasks, "S002.T001").get("agents_status"), "none")
eq("no advisory names a brief whose look-alikes are prose",
   [a for a in payload["advisories"] if "S002.T001" in a], [])
eq("sprint costs add up to the corpus total",
   round(sum(s.get("cost_usd") or 0 for s in payload["sprints"]), 2), uc.get("usd_total"))
eq("model shares come from unrounded sums and add to 1",
   round(sum(m.get("share", 0) for m in uc.get("by_model", [])), 6), 1.0)

# 12. The parser itself: all four parts or nothing.
import pm_briefs as B
ok, err = B.parse_cost("$12.00 est. · 2,500 tok · opus-5-5 $12.00 · list prices 2026-11-03")
eq("a plain token count with commas", (ok or {}).get("tokens"), 2500)
ok, err = B.parse_cost("$1,204.50 est. · 3.1B tok · opus-5-5 $1,204.50 · list prices 2026-11-03")
eq("thousands in dollars, billions of tokens",
   ((ok or {}).get("usd"), (ok or {}).get("tokens")), (1204.5, 3100000000))
ok, err = B.parse_cost("$0.31 est. · 98k tok · haiku-5-5 $0.01 · sonnet-5-5 $0.30 · list prices 2026-11-03")
eq("models are sorted largest first",
   [m["model"] for m in (ok or {}).get("models", [])], ["sonnet-5-5", "haiku-5-5"])
for label, raw in (
        ("no est. marker", "$4.10 · 1.24M tok · opus-5-5 $4.10 · list prices 2026-11-03"),
        ("no price date", "$4.10 est. · 1.24M tok · opus-5-5 $4.10"),
        ("no model", "$4.10 est. · 1.24M tok · list prices 2026-11-03"),
        ("models do not add up", "$9.00 est. · 1.24M tok · opus-5-5 $4.10 · list prices 2026-11-03"),
        ("a bad date", "$4.10 est. · 1.24M tok · opus-5-5 $4.10 · list prices 2026-13-45"),
        ("empty", "")):
    ok, err = B.parse_cost(raw)
    eq("malformed: %s gives no figure" % label, ok, None)
    eq("malformed: %s says why" % label, bool(err), True)

# 13. Agent usage per type (ADR-0070): the bold line, a malformed line, none.
ag = {a.get("type"): a for a in (at(tasks, "S001.T001").get("agents") or [])}
eq("an Agents line gives one entry per type", sorted(ag), ["investigator", "reviewer"])
rv = ag.get("reviewer", {})
eq("runs", rv.get("runs"), 2)
eq("outcomes", rv.get("outcomes"), {"ok": 1, "partial": 1})
eq("tokens", rv.get("tokens"), 1230000)
eq("est. cost", rv.get("usd"), 2.40)
eq("a single model covers every run", rv.get("models"), [{"model": "sonnet-5-5", "runs": 2}])
eq("duration in seconds", rv.get("seconds"), 226)
eq("an Agents line says so", at(tasks, "S001.T001").get("agents_status"), "recorded")
eq("a malformed Agents line yields no entries", at(tasks, "S001.T002").get("agents"), None)
eq("a malformed Agents line is marked", at(tasks, "S001.T002").get("agents_status"), "malformed")
eq("a malformed Agents line is one advisory",
   len([a for a in payload["advisories"] if "S001.T002" in a and "Agents" in a]), 1)
eq("no Agents line is marked none", at(tasks, "S002.T001").get("agents_status"), "none")
ex = {a["type"]: a for a in (at(tasks, "S002.T002").get("agents") or [])}.get("Explore", {})
eq("an unpriced type has no USD", ex.get("usd"), None)
eq("a model mix keeps its counts",
   ex.get("models"), [{"model": "haiku-5-5", "runs": 2}, {"model": "sonnet-5-5", "runs": 1}])
eq("a requested model is kept",
   {a["type"]: a for a in (at(tasks, "S002.T002").get("agents") or [])}.get("reviewer", {}).get("requested"),
   "opus-5-5")
ua = payload["units"].get("agents") or {}
eq("tasks with an Agents line, `none` included", ua.get("recorded"), 3)
eq("closed tasks without one", ua.get("closed_without"), 2)
by = {a["type"]: a for a in ua.get("by_type", [])}
eq("types ordered by runs, then name", [a["type"] for a in ua.get("by_type", [])],
   ["Explore", "reviewer", "investigator"])
eq("summed runs and outcomes",
   (by.get("reviewer", {}).get("runs"), by.get("reviewer", {}).get("outcomes")),
   (3, {"ok": 2, "partial": 1}))
eq("summed tokens", by.get("reviewer", {}).get("tokens"), 1530000)
eq("summed est. cost", by.get("reviewer", {}).get("usd"), 3.50)
eq("summed model mix", by.get("reviewer", {}).get("models"),
   [{"model": "sonnet-5-5", "runs": 2}, {"model": "opus-5-5", "runs": 1}])
eq("total and average duration",
   (by.get("reviewer", {}).get("seconds"), by.get("reviewer", {}).get("avg_seconds")), (300, 100.0))
eq("an unpriced type sums to no USD and counts its runs",
   (by.get("Explore", {}).get("usd"), by.get("Explore", {}).get("unpriced_runs")), (None, 3))
# agent-watch's forms (S019.T023): an empty session and `**Agents**: none`.
z = at(tasks, "S002.T003")
eq("an empty session is a record of zero spend",
   ((z.get("cost") or {}).get("usd"), (z.get("cost") or {}).get("models"), z.get("cost_status")),
   (0.0, [], "recorded"))
eq("`**Agents**: none` is a record of no agents",
   (z.get("agents"), z.get("agents_status")), ([], "recorded"))
eq("per sprint by type",
   [(a["type"], a["runs"]) for a in (at(sprints, "S001").get("agents") or [])],
   [("reviewer", 2), ("investigator", 1)])
eq("per sprint by type, the open sprint",
   [(a["type"], a["runs"]) for a in (at(sprints, "S002").get("agents") or [])],
   [("Explore", 3), ("reviewer", 1)])

ok, err = B.parse_cost("$4.10 est. · 1.2M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 · 40k tok unpriced · list prices 2026-12-11")
eq("unpriced tokens make the total a lower bound",
   ((ok or {}).get("unpriced_tokens"), (ok or {}).get("lower_bound"), err), (40000, True, None))
ok, err = B.parse_cost("$0.00 est. · 0 tok · list prices 2026-12-11")
eq("an empty session parses", ((ok or {}).get("usd"), (ok or {}).get("tokens"), err), (0.0, 0, None))
ok, err = B.parse_cost("$0.40 est. · 1.2k tok · m1 $0.40 · list prices 2026-12-11")
eq("any model id, one-decimal k", ((ok or {}).get("tokens"), [m["model"] for m in (ok or {}).get("models", [])]),
   (1200, ["m1"]))
ok, err = B.parse_cost("$0.01+ est. · 150k tok · haiku-5-5 $0.01+ · list prices 2026-12-11")
eq("a lower-bound model makes a lower-bound total",
   ((ok or {}).get("usd"), (ok or {}).get("lower_bound"),
    [(m["model"], m["usd"], m.get("lower_bound")) for m in (ok or {}).get("models", [])], err),
   (0.01, True, [("haiku-5-5", 0.01, True)], None))
ok, err = B.parse_cost("$4.11+ est. · 1.3M tok · opus-5-5 $2.90 · haiku-5-5 $0.01+ · sonnet-5-5 $1.20 · 40k tok unpriced · list prices 2026-12-11")
eq("a + total with a + model and unpriced tokens",
   ((ok or {}).get("usd"), (ok or {}).get("lower_bound"), (ok or {}).get("unpriced_tokens"),
    [m["model"] for m in (ok or {}).get("models", [])], err),
   (4.11, True, 40000, ["opus-5-5", "sonnet-5-5", "haiku-5-5"], None))
ok, err = B.parse_cost("$4,100.00 est. · 1,240,000 tok · opus-5-5 $4,100.00 · list prices 2026-11-03")
eq("grouped thousands", ((ok or {}).get("usd"), (ok or {}).get("tokens"), err), (4100.0, 1240000, None))
for label, raw in (
        ("a misplaced comma reads as no number", "$4,10 est. · 1M tok · m1 $4,10 · list prices 2026-11-03"),
        ("a comma in the tokens", "$4.10 est. · 1,24M tok · m1 $4.10 · list prices 2026-11-03"),
        ("a total too long to be a figure", "$" + "9" * 400 + " est. · 1M tok · m1 $1.00 · list prices 2026-11-03"),
        ("tokens too long to be a count", "$1.00 est. · " + "9" * 400 + " tok · m1 $1.00 · list prices 2026-11-03")):
    try:
        ok, err = B.parse_cost(raw)
    except Exception as exc:  # the build must never die on a brief
        ok, err = "raised", repr(exc)
    eq("refused: %s" % label, (ok, bool(err)), (None, True))
for label, raw in (
        ("agent tokens too long", "scout 1 run · 1 ok · " + "9" * 400 + " tok · $0.01 · m1 · 1s"),
        ("agent dollars misplaced comma", "scout 1 run · 1 ok · 1k tok · $1,0 · m1 · 1s")):
    try:
        ok, err = B.parse_agents(raw)
    except Exception as exc:
        ok, err = "raised", repr(exc)
    eq("refused: %s" % label, (ok, bool(err)), (None, True))

# The KPI's token text matches the page's compact formatter (review L6).
import pm_metrics as M
eq("KPI tokens: 999,600", M.tokens_text(999600), "999.6k")
eq("KPI tokens: 3.1B", M.tokens_text(3100000000), "3.1B")
eq("KPI tokens: 1.24M", M.tokens_text(1240000), "1.24M")
eq("KPI tokens: 980", M.tokens_text(980), "980")

# validate() checks the new fields (review L5).
import copy
bad = copy.deepcopy(payload)
bad["tasks"][0]["cost_status"] = "maybe"
bad["tasks"][1]["cost_status"] = "malformed"; bad["tasks"][1]["cost"] = {"usd": 1}
bad["tasks"][2]["agents"] = "reviewer"; bad["tasks"][2]["agents_status"] = "recorded"
bad["tasks"][3]["cost"] = {"usd": "4.10", "tokens": 1, "models": [], "price_date": "x"}
bad["tasks"][3]["cost_status"] = "recorded"
problems = D.validate(bad)
eq("validate refuses an unknown status", any("cost_status" in p and "maybe" in p for p in problems), True)
eq("validate refuses malformed with a value", any("malformed" in p and "null" in p for p in problems), True)
eq("validate refuses agents that are not a list", any("agents" in p and "list" in p for p in problems), True)
eq("validate refuses a non-numeric cost", any("cost" in p and "usd" in p for p in problems), True)

for label, raw in (
        ("a + total with nothing to bound it", "$4.10+ est. · 1.24M tok · opus-5-5 $4.10 · list prices 2026-12-11"),
        ("a + model under a total without one", "$0.01 est. · 150k tok · haiku-5-5 $0.01+ · list prices 2026-12-11"),
        ("unpriced tokens twice", "$1.00 est. · 1k tok · m1 $1.00 · 1k tok unpriced · 2k tok unpriced · list prices 2026-12-11"),):
    ok, err = B.parse_cost(raw)
    eq("malformed: %s gives no figure" % label, ok, None)

# 14. The agents parser: every field or nothing.
ok, err = B.parse_agents("scout 2 runs · 1 ok 1 running · 1.2k tok · $1.10+ · m1 · 3s")
eq("a partly priced type is a lower bound; `running` is an outcome",
   ((ok or [{}])[0].get("usd"), (ok or [{}])[0].get("usd_lower_bound"), (ok or [{}])[0].get("outcomes")),
   (1.10, True, {"ok": 1, "running": 1}))
ok, err = B.parse_agents("none")
eq("`none` is no agents", (ok, err), ([], None))
ok, err = B.parse_agents("tester 1 run · 1 ok · 980 tok · $0.01 · haiku-5-5 · 9s")
eq("plain tokens, seconds only", ((ok or [{}])[0].get("tokens"), (ok or [{}])[0].get("seconds")), (980, 9))
ok, err = B.parse_agents("debugger 2 runs · 2 ok · 2M tok · $5.00 · opus-5-5 ×1, sonnet-5-5 ×1 (req opus-5-5) · 1h")
eq("a mix with a requested model, hours",
   ((ok or [{}])[0].get("requested"), (ok or [{}])[0].get("seconds")), ("opus-5-5", 3600))
for label, raw in (
        ("outcomes do not add up", "reviewer 2 runs · 1 ok · 1M tok · $1.00 · sonnet-5-5 · 1m"),
        ("the mix does not add up", "reviewer 2 runs · 2 ok · 1M tok · $1.00 · sonnet-5-5 ×1 · 1m"),
        ("no duration", "reviewer 1 run · 1 ok · 1M tok · $1.00 · sonnet-5-5"),
        ("no dollar sign", "reviewer 1 run · 1 ok · 1M tok · 1.00 · sonnet-5-5 · 1m"),
        ("a bad duration", "reviewer 1 run · 1 ok · 1M tok · $1.00 · sonnet-5-5 · soon"),
        ("one bad entry spoils the line",
         "reviewer 1 run · 1 ok · 1M tok · $1.00 · sonnet-5-5 · 1m; scout lots"),
        ("a type twice", "scout 1 run · 1 ok · 1k tok · $0.01 · haiku-5-5 · 1s; scout 1 run · 1 ok · 1k tok · $0.01 · haiku-5-5 · 1s"),
        ("empty", "")):
    ok, err = B.parse_agents(raw)
    eq("malformed agents: %s gives nothing" % label, ok, None)
    eq("malformed agents: %s says why" % label, bool(err), True)

if fail:
    print("check-dashboard.sh: FAILED")
    for f in fail:
        print("  FIXTURE MISMATCH: %s" % f)
    sys.exit(1)

print("check-dashboard.sh: OK (%d assertions, sprint-brief fixture)" % checks)
PY

# ---------------------------------------------------------------------------
# A CONVERTED repository (ADR-0066): decisions named both `NNNN-x.md` and
# `ADR-NNNN-x.md`, briefs renamed to S###.T###, and commits made BEFORE the
# rename still naming the old `(TASK-NNNN)` ids, which `.ai/id-map.tsv` resolves.
# Unlike the fixture above this one needs git: the evidence is commit subjects.
# The fixture is copied into a throwaway repository and committed there.
# ---------------------------------------------------------------------------
command -v git >/dev/null 2>&1 || {
  echo "check-dashboard.sh: MISSING prerequisite: git" >&2; exit 1; }

SKILL="$SKILL" python3 - <<'PY'
import os
import shutil
import subprocess
import sys
import tempfile

skill = os.environ["SKILL"]
sys.path.insert(0, os.path.join(skill, "dashboard"))
import pm_dashboard as D

src = os.path.join(skill, "fixtures", "dashboard-converted")
if not os.path.isdir(src):
    sys.exit("check-dashboard.sh: missing fixture at %s" % src)

fail = []
checks = 0


def eq(label, got, want):
    global checks
    checks += 1
    if got != want:
        fail.append("%s: got %r, want %r" % (label, got, want))


def git(repo, date, *args):
    env = dict(os.environ, GIT_AUTHOR_DATE=date + "T12:00:00",
               GIT_COMMITTER_DATE=date + "T12:00:00",
               GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid",
               GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_SYSTEM=os.devnull)
    subprocess.run(["git", "-C", repo] + list(args), env=env, check=True,
                   capture_output=True, text=True)


def commit(repo, date, subject):
    with open(os.path.join(repo, "work.txt"), "a") as fh:
        fh.write(subject + "\n")
    git(repo, date, "add", "-A")
    git(repo, date, "commit", "-q", "-m", subject)


def build(tmp, with_map):
    repo = os.path.join(tmp, "map" if with_map else "nomap")
    shutil.copytree(src, os.path.join(repo, ".ai"))
    if not with_map:
        os.remove(os.path.join(repo, ".ai", "id-map.tsv"))
    # 0002 loses its **Date** header, so only git can date it; the layout
    # switch then renames it (S017.T009: renamed ADRs lost their dates).
    legacy = os.path.join(repo, ".ai", "decisions", "0002-legacy-name.md")
    with open(legacy, encoding="utf-8") as fh:
        body = [l for l in fh if not l.startswith("**Date**:")]
    with open(legacy, "w", encoding="utf-8") as fh:
        fh.writelines(body)
    git(repo, "2026-02-01", "init", "-q")
    commit(repo, "2026-02-01", "Add the converted briefs")
    commit(repo, "2026-03-10", "Do alpha before the rename (TASK-0101)")
    commit(repo, "2026-03-12", "Do beta after the rename (S011.T002)")
    git(repo, "2026-03-15", "mv", ".ai/decisions/0002-legacy-name.md",
        ".ai/decisions/ADR-0002-legacy-name.md")
    commit(repo, "2026-03-15", "Rename the decision onto the one convention")
    return repo


tmp = tempfile.mkdtemp(prefix="check-dashboard-")
try:
    with_map = D.build_payload(build(tmp, True))
    no_map = D.build_payload(build(tmp, False))
finally:
    shutil.rmtree(tmp, ignore_errors=True)

for label, payload in (("with a map", with_map), ("without a map", no_map)):
    eq("decisions of both spellings are counted (%s)" % label,
       [d["number"] for d in payload["decisions"]], [1, 2, 3])
    eq("the corpus is the sprint-brief shape (%s)" % label,
       payload["project"]["corpus_shape"], "sprint_brief")
    eq("every converted brief is read (%s)" % label, len(payload["tasks"]), 3)

third = {d["number"]: d for d in with_map["decisions"]}.get(3, {})
eq("a decision keeps its title", third.get("title"), "Prefixed file name")
eq("an ADR- name still reads supersession", third.get("superseded_by"), 4)
second = {d["number"]: d for d in with_map["decisions"]}.get(2, {})
eq("a renamed decision keeps the date it was first added",
   (second.get("path"), second.get("date"), second.get("date_source")),
   (".ai/decisions/ADR-0002-legacy-name.md", "2026-02-01", "git_added"))

tasks = {t["id"]: t for t in with_map["tasks"]}
eq("an old-id commit dates the renamed brief's close",
   tasks["S011.T001"]["closed_at"], "2026-03-10")
eq("a new-id commit dates its brief's close",
   tasks["S011.T002"]["closed_at"], "2026-03-12")
eq("an open brief has no close", tasks["S011.T003"]["closed_at"], None)
eq("a renamed brief's `- Status:` line is read", tasks["S011.T001"]["state"], "done")
eq("a bolded `**Status**:` line is read", tasks["S011.T003"]["state"], "pending")

eq("a `- Cost:` bullet is read",
   (tasks["S011.T001"].get("cost") or {}).get("usd"), 1.50)
eq("a `- Cost:` bullet keeps every model",
   [m["model"] for m in (tasks["S011.T001"].get("cost") or {}).get("models", [])],
   ["opus-5-5", "haiku-5-5"])

eq("unpriced tokens in the bullet form",
   ((tasks["S011.T001"].get("cost") or {}).get("unpriced_tokens"),
    (tasks["S011.T001"].get("cost") or {}).get("lower_bound")), (40000, True))
eq("the corpus total is a lower bound", with_map["units"]["cost"].get("lower_bound"), True)
eq("a `$1.20+` entry is a lower bound",
   [(a["usd"], a["usd_lower_bound"]) for a in (tasks["S011.T001"].get("agents") or [])],
   [(1.20, True)])
eq("its type's sum stays a lower bound",
   [a.get("usd_lower_bound") for a in with_map["units"]["agents"]["by_type"]], [True])
eq("a `- Agents:` bullet is read",
   [(a["type"], a["runs"], a["seconds"]) for a in (tasks["S011.T001"].get("agents") or [])],
   [("builder", 1, 3723)])

named = {c["subject"]: c["task_ids"] for c in with_map["commits"]}
eq("an old-id commit also names the new id",
   sorted(named["Do alpha before the rename (TASK-0101)"]), ["S011.T001", "TASK-0101"])
eq("a new-id commit is unchanged",
   named["Do beta after the rename (S011.T002)"], ["S011.T002"])

nm = {t["id"]: t for t in no_map["tasks"]}
eq("without a map the old id links nothing",
   nm["S011.T001"]["closed_at"] != "2026-03-10", True)

if fail:
    print("check-dashboard.sh: FAILED")
    for f in fail:
        print("  CONVERTED FIXTURE MISMATCH: %s" % f)
    sys.exit(1)

print("check-dashboard.sh: OK (%d assertions, converted repository)" % checks)
PY

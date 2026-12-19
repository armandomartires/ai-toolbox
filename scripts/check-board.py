#!/usr/bin/env python3
"""Check that the Compass board .ai/GOALS.md agrees with the records it repeats.

The board is read by mods/task-compass (core/board.ts): a "## " heading is a
sprint, a top-level "- [c] ID - title" item is a task (S###.T###) or an
ADR-####, and the first indented detail line under it names its record. "[ ]" to do, "[>]"
in progress, "[?]" review, "[!]" blocked, "[x]" done; a plain "- B-NNN ..."
item is a backlog entry. Checked, with file:line for each finding:

  a. every task item's id has exactly one brief under .ai/tasks/, and its path
     line names that brief; every brief is on the board exactly once;
  b. an item is [x] if and only if its brief reads done or cancelled (a
     cancelled or superseded brief is [x], as the board writes it); an open
     brief may be [ ], [>], [~], [?], [!] or no box at all (the boxes the mod
     reads, case-insensitively: [X] is [x]);
  c. a task sits under the "## S###" heading of its id's sprint;
  d. the backlog's B-ids equal the ids of the entries under "## Open" in
     .ai/35.AD_HOC_TASKS.md ("### NNN." is B-NNN);
  e. an ADR item's path line names an existing .ai/decisions/ADR-NNNN-*.md.

An item that is neither a task nor an ADR (REVIEW-, GATE, S10.4: the oldest
sprints carry a few) is not checked. A brief's status is read as the dashboard's
index reads it (skills/project-workflow/scripts/ai_index.py parse_brief), so
the older "## Status" briefs count; a brief it cannot read is a finding.

WHAT THIS PROVES: the board lists the briefs, ADRs and open entries that exist,
in the right sprint and with a box that is not contradicted by the brief. WHAT
IT DOES NOT PROVE: that an open box is the right one of [ ] [>] [?] [!], or that
an item's title says what the brief does.

Usage: check-board.py [repo-root]   (a fixture root, for red proofs)
Exit 0 clean, 1 on any finding. Python 3, standard library only.
"""
import glob
import importlib.util
import os
import re
import sys

root = sys.argv[1] if len(sys.argv) > 1 else "."
here = os.path.dirname(os.path.abspath(__file__))
board = os.path.join(root, ".ai/GOALS.md")
adhoc = os.path.join(root, ".ai/35.AD_HOC_TASKS.md")

spec = importlib.util.spec_from_file_location(
    "ai_index", os.path.join(here, "..", "skills/project-workflow/scripts/ai_index.py"))
ai_index = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ai_index)

ITEM = re.compile(r"^[-*+]\s+(?:\[(.)\]\s+)?(.*)$")
TASK = re.compile(r"^(S\d{3})\.T\d{3}\b")
ADR = re.compile(r"^ADR-\d{4}\b")
BACKLOG = re.compile(r"^B-(\d+)\b")
OPEN_BOXES = (" ", ">", "~", "?", "!", None)   # board.ts MARKERS; no box is "backlog"
findings = []


def say(where, msg):
    findings.append("BOARD: %s: %s" % (where, msg))


def read(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read().split("\n")
    except OSError as e:
        print("BOARD: cannot read %s (%s)" % (path, e))
        sys.exit(1)


board_lines = read(board)
adhoc_lines = read(adhoc)
rel = ".ai/GOALS.md"

# Briefs: id -> list of (file name, state or None), via the index's own parser.
cfg = dict(ai_index.INDEX_DEFAULTS)
briefs = {}
tdir = os.path.join(root, ".ai/tasks")
for name in sorted(os.listdir(tdir)) if os.path.isdir(tdir) else []:
    m = ai_index.BRIEF_RE.match(name)
    if not m:
        continue
    task_id = "S%s.T%s" % (m.group(1), m.group(2))
    parsed, why = ai_index.parse_brief(os.path.join(tdir, name), name, cfg)
    briefs.setdefault(task_id, []).append((name, parsed["state"] if parsed else None, why))

# The board: sprints, items with their path line, backlog ids.
sprint, in_comment = None, False
tasks, adrs, backlog = [], [], {}
for n, raw in enumerate(board_lines, 1):
    line = raw.rstrip()
    if in_comment:
        in_comment = "-->" not in line
        continue
    if line.lstrip().startswith("<!--"):
        in_comment = "-->" not in line
        continue
    h = re.match(r"^##\s+(.+)$", line)
    if h:
        sprint = h.group(1)
        continue
    if raw[:1] in (" ", "\t") or not line:
        continue
    it = ITEM.match(line)
    if not it:
        continue
    box, text = it.group(1), it.group(2)
    if box is not None:
        box = box.lower()
    nxt = board_lines[n].strip() if n < len(board_lines) else ""
    path = nxt if (n < len(board_lines) and board_lines[n][:1] in (" ", "\t")) else ""
    if TASK.match(text):
        tasks.append((n, sprint, box, TASK.match(text).group(0), path))
    elif ADR.match(text):
        adrs.append((n, box, ADR.match(text).group(0), path))
    elif BACKLOG.match(text):
        b = int(BACKLOG.match(text).group(1))
        if b in backlog:
            say("%s:%d" % (rel, n), "B-%03d is on the backlog twice (also line %d)" % (b, backlog[b]))
        backlog[b] = n

seen = {}
for n, spr, box, tid, path in tasks:
    where = "%s:%d" % (rel, n)
    if tid in seen:
        say(where, "%s is on the board twice (also line %d)" % (tid, seen[tid]))
    seen[tid] = n
    found = briefs.get(tid, [])
    if len(found) != 1:
        say(where, "%s has %d briefs under .ai/tasks/, expected one" % (tid, len(found)))
        continue
    name, state, why = found[0]
    if path != ".ai/tasks/" + name:
        say(where, "%s's path line reads %r, expected .ai/tasks/%s" % (tid, path, name))
    if state is None:
        say(where, "%s's brief has no readable status (%s)" % (tid, why))
        continue
    closed = state in ("done", "cancelled")
    if box == "x" and not closed:
        say(where, "%s is [x] but its brief reads %s" % (tid, state))
    elif box != "x" and closed:
        say(where, "%s is [%s] but its brief reads %s" % (tid, box, state))
    elif box != "x" and box not in OPEN_BOXES:
        say(where, "%s has an unknown box [%s]" % (tid, box))
    if not (spr or "").startswith(tid.split(".")[0] + " ") and (spr or "") != tid.split(".")[0]:
        say(where, "%s sits %s, not under its sprint %s"
            % (tid, "under '## %s'" % spr if spr else "before any '## ' heading", tid.split(".")[0]))

for tid in sorted(briefs):
    if tid not in seen:
        say(rel, "brief %s is not on the board" % briefs[tid][0][0])

for n, box, aid, path in adrs:
    where = "%s:%d" % (rel, n)
    ok = path.startswith(".ai/decisions/" + aid + "-") and os.path.isfile(os.path.join(root, path))
    if not ok or not glob.glob(os.path.join(root, ".ai/decisions", aid + "-*.md")):
        say(where, "%s's path line %r is not an existing .ai/decisions/%s-*.md" % (aid, path, aid))

# d. the backlog against the open ad-hoc entries
section, open_ids = None, {}
for n, line in enumerate(adhoc_lines, 1):
    h = re.match(r"^## (\w+)", line)
    if h:
        section = h.group(1).lower()
        continue
    e = re.match(r"^### (\d+)\. ", line)
    if e and section == "open":
        open_ids[int(e.group(1))] = n
for b in sorted(set(open_ids) - set(backlog)):
    say(".ai/35.AD_HOC_TASKS.md:%d" % open_ids[b], "B-%03d is open but not in the board's backlog" % b)
for b in sorted(set(backlog) - set(open_ids)):
    say("%s:%d" % (rel, backlog[b]), "B-%03d is on the board's backlog but not open in the ad-hoc list" % b)

for f in findings:
    print(f)
if findings:
    sys.exit(1)
print("check-board: OK (%d task items, %d briefs, %d ADRs, %d backlog)"
      % (len(tasks), sum(len(v) for v in briefs.values()), len(adrs), len(backlog)))

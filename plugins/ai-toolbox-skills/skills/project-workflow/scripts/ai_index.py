#!/usr/bin/env python3
"""Generate the summary sections of 20.PLAN.md and 30.ROADMAP.md from the task briefs.

Driven by `ai_index.py <command>`; standard library only (Python 3.8+).

WHY THIS EXISTS. A task's status has one home: its own brief
(`tasks/S###.T###_Name.md`, the bold `**Status**:` line). The plan and roadmap
used to repeat that status by hand, so every MR that closed a task edited the
same few lines, and two open MRs always conflicted on them. Here those
summaries are GENERATED between markers, so an MR touches only its own brief
and the summaries follow from it.

TWO MODES. With COMMITTED BLOCKS the summaries are written into the files
between markers and committed. In VIEW mode the files carry no markers: `show`
prints the same blocks on demand and nothing generated is committed, so MRs
that change different briefs share no line at all (committed blocks still
conflict in the blocks, and `repair` then changes the MR's diff).

THE MARKERS. A block is generated only where its markers exist (adding them is
the opt-in; `project-migration` adds them):

    <!-- GENERATED:<id> START -->
    ...generated text...
    <!-- GENERATED:<id> END -->

Everything outside a block is left byte for byte alone. Never edit between the
markers; edit the brief and run `generate`. Block ids:

    plan-current-sprint, plan-in-flight, plan-recently-completed,
    plan-attention                        in 20.PLAN.md
    roadmap-sprint-history                in 30.ROADMAP.md
    roadmap-archive                       in archive/30.ROADMAP.archive.md
    last-updated, size                    inline (same line), in either file

COMMANDS
    show [BLOCK...] [--format md|json]
                          print the blocks from the briefs; needs no markers
                          and writes nothing (the view)
    generate [--dry-run]  rewrite the blocks (a second run changes nothing)
    check                 exit 1 and print the diff if any block is stale; this
                          is the CI gate (no bot commit on main is needed).
                          With no markers in either file (view mode) it checks
                          the briefs instead: a readable status, a summary
                          within its length, a known Owner attention word
    repair [FILE...]      during a rebase or merge, resolve conflict hunks that
                          lie only inside generated blocks, then regenerate;
                          exit 3 and change nothing if a hunk needs judgement
    adopt [--write]       put the markers into a hand-written plan and roadmap
                          (a dry run by default; nothing is dropped)
    adopt --view [--write]
                          replace the generated sections with pointer lines to
                          `show`, add no markers; sprint rows no brief covers
                          move to the archive (a dry run by default)

Options: --repo DIR (default: the current directory), --root DIR (the .ai
layer, default from .ai-layout.json, else `.ai/`).

CONFIG (`.ai-workflow.json`, optional; absent means the defaults; an unknown
key is an error): see references/generated-sections.md.

EXIT: 0 ok; 1 stale, over budget, unparseable under `strict`, or (view mode)
a brief that fails its check; 2 usage or not
applicable (a forge tracker keeps no files); 3 `repair` needs judgement.
"""
import argparse
import difflib
import fnmatch
import json
import os
import re
import subprocess
import sys

DEFAULT_ROOT = ".ai"
PLAN = "20.PLAN.md"
ROADMAP = "30.ROADMAP.md"
ARCHIVE = os.path.join("archive", "30.ROADMAP.archive.md")
CONFIG = ".ai-workflow.json"

BLOCK_IDS = ("plan-current-sprint", "plan-in-flight", "plan-recently-completed",
             "plan-attention", "roadmap-sprint-history", "roadmap-archive",
             "last-updated", "size")
INLINE_IDS = ("last-updated", "size")

BRIEF_RE = re.compile(r"^S(\d{3})\.T(\d{3})_([A-Za-z0-9_-]+)\.md$")
FIELD_RE = re.compile(r"^\*\*([A-Za-z][A-Za-z ]*)\*\*:[ \t]*(.*?)[ \t]*$")
# The older brief schema writes `- Status: done` under a `## Status` heading
# (ADR-0066 clause 4: briefs written before the switch keep their shape).
LEGACY_FIELD_RE = re.compile(r"^[-*][ \t]+(Status|Created|Updated):[ \t]*(.*?)[ \t]*$")
SPRINT_RE = re.compile(r"S(\d{3})_([A-Za-z0-9-]+)")
DATE_RE = re.compile(r"\b(\d{4}-\d{2}-\d{2})\b")
START_RE = r"<!-- GENERATED:%s START -->"
END_RE = r"<!-- GENERATED:%s END -->"
ANY_MARKER = re.compile(r"<!-- GENERATED:([a-z-]+) (START|END) -->")

# Status vocabulary. The brief schema's own words come first; the aliases are
# what other corpora write. Matched on the lowercased prefix, markup removed.
VOCAB = (
    ("cancelled", ("cancelled", "canceled", "superseded", "withdrawn")),
    ("done", ("completed", "complete", "closed", "done")),
    ("blocked", ("blocked", "waiting")),
    ("review", ("in review", "review")),
    ("in progress", ("in progress", "in_progress", "wip")),
    ("not started", ("not started", "not_started", "planned", "ready", "todo", "open")),
)
OPEN_STATES = ("not started", "in progress", "review", "blocked")

INDEX_DEFAULTS = {
    "sprint_order": "desc",       # newest sprint first in the history table
    "plan_budget_bytes": None,    # counted size of 20.PLAN.md; None = unchecked
    "roadmap_budget_bytes": None,  # counted size of 30.ROADMAP.md
    "rolloff": "archive",         # archive | shorten | off (see the reference)
    "recent_sprints": 3,          # closed sprints kept in "Recently completed"
    "summary_max_chars": 160,
    "strict": False,              # an unreadable brief fails check
    "ignore": ["*.change-record.md"],
}
FAST_LANE_DEFAULTS = {
    "enabled": False,
    "allow": ["<root>/**"],
    "deny": ["<root>/decisions/**"],
    "protected": [],
    "plan_mrs": "excluded",       # excluded | included
    "blocking_labels": [],         # the project's own labels; see agent-mr-flow.md
    "claim_label": "docs-only",   # what an author sets to ask for the lane
}
AUTHOR_REPAIR_DEFAULTS = {
    "enabled": False,
    "authorized_by": "",          # the ADR or task that authorizes it
    "max_rebases": 3,
    "max_bot_exchanges_per_hour": 5,
    "pause_label": "",            # required once enabled: the label that stops it
    "max_job_retries": 1,
}
# Read by the session scripts, not here (S020.T005): kept in the one config so
# that a key they read is a key this refuses when misspelt.
SESSION_DEFAULTS = {
    "gate": "",                   # a repo-relative script, or a list of commands (S019.T038); worktree.sh probes it
    "branch_tool": "",            # worktree.sh add makes agent/<tool>/<name> when set (S019.T038)
    "home_exception": "",         # why the checkout is not at its home (ADR-0074); repo-home.sh, doctor.sh
}
CONFIG_DEFAULTS = {"index": INDEX_DEFAULTS, "fast_lane": FAST_LANE_DEFAULTS,
                   "author_repair": AUTHOR_REPAIR_DEFAULTS, "session": SESSION_DEFAULTS}


class Refusal(Exception):
    """A condition the user must fix; exit 2 with the message."""


def say(msg):
    print("ai_index.py: %s" % msg, file=sys.stderr)


# ---------------------------------------------------------------------------
# layout, tracker, config
# ---------------------------------------------------------------------------

def layout_root(repo, override=None):
    if override:
        return override.rstrip("/\\")
    path = os.path.join(repo, ".ai-layout.json")
    if os.path.isfile(path):
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh)
            return str(data.get("root") or DEFAULT_ROOT).rstrip("/\\")
        except (ValueError, OSError):
            raise Refusal("%s is not valid JSON; fix it, it is never guessed past" % path)
    return DEFAULT_ROOT


def tracker(repo):
    """`files` unless tracker.conf says otherwise (a missing file means files)."""
    path = os.path.join(repo, "tracker.conf")
    if not os.path.isfile(path):
        return "files"
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            m = re.match(r"^\s*tracker\s*=\s*(\S+)", line)
            if m:
                return m.group(1)
    return "files"


def load_config(repo):
    """The merged config. An unknown key or a wrong type is a Refusal."""
    cfg = {k: dict(v) for k, v in CONFIG_DEFAULTS.items()}
    path = os.path.join(repo, CONFIG)
    if not os.path.isfile(path):
        return cfg
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except ValueError as exc:
        raise Refusal("%s: not valid JSON (%s)" % (CONFIG, exc))
    if not isinstance(data, dict):
        raise Refusal("%s: the top level must be an object" % CONFIG)
    for section, body in data.items():
        if section not in CONFIG_DEFAULTS:
            raise Refusal("%s: unknown section %r; known: %s"
                          % (CONFIG, section, ", ".join(CONFIG_DEFAULTS)))
        if not isinstance(body, dict):
            raise Refusal("%s: %s must be an object" % (CONFIG, section))
        for key, value in body.items():
            if key not in CONFIG_DEFAULTS[section]:
                raise Refusal("%s: unknown key %s.%s; known: %s" % (
                    CONFIG, section, key, ", ".join(CONFIG_DEFAULTS[section])))
            default = CONFIG_DEFAULTS[section][key]
            if (section, key) == ("session", "gate") and isinstance(value, list):
                if not value or not all(isinstance(c, str) and c.strip() and "\n" not in c
                                        for c in value):
                    raise Refusal("%s: session.gate as a list must hold one-line commands"
                                  % CONFIG)
                cfg[section][key] = value
                continue
            if (section, key) == ("session", "branch_tool") and isinstance(value, str) \
                    and value and not re.fullmatch(r"[A-Za-z0-9._-]+", value):
                raise Refusal("%s: session.branch_tool must be a name of [A-Za-z0-9._-]" % CONFIG)
            if default is not None and not isinstance(value, type(default)) \
                    and not (isinstance(default, int) and isinstance(value, int)):
                raise Refusal("%s: %s.%s must be %s" % (
                    CONFIG, section, key, type(default).__name__))
            if default is None and value is not None and not isinstance(value, int):
                raise Refusal("%s: %s.%s must be an integer or null" % (CONFIG, section, key))
            cfg[section][key] = value
    idx = cfg["index"]
    if idx["sprint_order"] not in ("asc", "desc"):
        raise Refusal("%s: index.sprint_order is asc or desc" % CONFIG)
    if idx["rolloff"] not in ("archive", "shorten", "off"):
        raise Refusal("%s: index.rolloff is archive, shorten or off" % CONFIG)
    if cfg["fast_lane"]["plan_mrs"] not in ("excluded", "included"):
        raise Refusal("%s: fast_lane.plan_mrs is excluded or included" % CONFIG)
    if cfg["author_repair"]["enabled"] and not cfg["author_repair"]["authorized_by"]:
        raise Refusal("%s: author_repair.enabled needs author_repair.authorized_by "
                      "(the ADR or task that authorizes force-pushing a rebased "
                      "branch; AGENTS.md rules forbid it otherwise)" % CONFIG)
    if cfg["author_repair"]["enabled"] and not cfg["author_repair"]["pause_label"]:
        raise Refusal("%s: author_repair.enabled needs author_repair.pause_label (the "
                      "project's label that stops a repair on one MR)" % CONFIG)
    return cfg


# ---------------------------------------------------------------------------
# briefs
# ---------------------------------------------------------------------------

def classify(status_raw):
    """One of the states in VOCAB, or None when the status cannot be read."""
    if status_raw is None:
        return None
    text = re.sub(r"[*`~]", "", status_raw).strip().lower()
    if not text or text.count("|") >= 3:      # an unfilled template line
        return None
    for state, prefixes in VOCAB:
        for p in prefixes:
            if text.startswith(p) and (len(text) == len(p) or not text[len(p)].isalnum()):
                return state
    return None


def first_sentence(text, limit):
    text = re.sub(r"\s+", " ", re.sub(r"<!--.*?-->", " ", text, flags=re.S)).strip()
    m = re.search(r"(?<=[.!?])\s", text)
    if m:
        text = text[:m.start()]
    if len(text) > limit:
        text = text[:limit - 1].rstrip() + "\u2026"
    return text


def parse_brief(path, name, cfg):
    """A dict for one brief, or (None, reason) when it cannot be used."""
    m = BRIEF_RE.match(name)
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
    fields, goal, i = {}, [], 0
    for i, line in enumerate(lines[:60]):
        if line.startswith("## "):
            break
        fm = FIELD_RE.match(line)
        if fm and fm.group(1) not in fields:
            fields[fm.group(1)] = fm.group(2)
    in_status = False                          # legacy `## Status` section
    for line in lines:
        if line.startswith("## "):
            in_status = line.strip() == "## Status"
        elif in_status:
            lm = LEGACY_FIELD_RE.match(line)
            if lm and lm.group(1) not in fields:
                fields[lm.group(1)] = lm.group(2).split("#", 1)[0].strip()
    # The first paragraph of "## Goal" (or "## Objective") is the fallback row text.
    for j, line in enumerate(lines):
        if line.strip() in ("## Goal", "## Objective"):
            para = []
            for nxt in lines[j + 1:]:
                if nxt.startswith("## "):
                    break
                if not nxt.strip():
                    if para and not all(p.startswith("<!--") or p.endswith("-->") for p in para):
                        break
                    continue
                para.append(nxt.strip())
            goal = para
            break
    state = classify(fields.get("Status"))
    if state is None:
        return None, "no readable **Status** (%r)" % fields.get("Status", "")
    limit = cfg["summary_max_chars"]
    summary = fields.get("Summary", "").strip()
    if not summary or summary.startswith("<!--"):
        summary = first_sentence(" ".join(goal), limit)
    elif len(summary) > limit:
        summary = first_sentence(summary, limit)
    sm = SPRINT_RE.search(fields.get("Sprint", "").replace("`", ""))
    attention = fields.get("Owner attention", "").strip()
    if attention.lower().startswith("none") or attention.startswith("<!--"):
        attention = ""
    theme = fields.get("Sprint theme", "").strip()
    return {
        "id": "S%s.T%s_%s" % (m.group(1), m.group(2), m.group(3)),
        "sprint": int(m.group(1)), "task": int(m.group(2)),
        "sprint_name": (sm.group(2) if sm and int(sm.group(1)) == int(m.group(1)) else None),
        "state": state, "summary": summary, "attention": attention,
        "theme": "" if theme.startswith("<!--") else theme,
        "created": (DATE_RE.search(fields.get("Created", "")) or [None, None])[1],
        "updated": (DATE_RE.search(fields.get("Updated", "")) or [None, None])[1],
    }, None


def read_briefs(root, cfg):
    tasks, warnings = [], []
    tdir = os.path.join(root, "tasks")
    if not os.path.isdir(tdir):
        return tasks, warnings
    for name in sorted(os.listdir(tdir)):
        if not BRIEF_RE.match(name):
            continue
        if any(fnmatch.fnmatch(name, pat) for pat in cfg["ignore"]):
            continue
        brief, why = parse_brief(os.path.join(tdir, name), name, cfg)
        if brief is None:
            warnings.append("%s: %s" % (name, why))
        else:
            tasks.append(brief)
    return tasks, warnings


def build_sprints(tasks):
    sprints = {}
    for t in tasks:
        s = sprints.setdefault(t["sprint"], {"n": t["sprint"], "name": None, "tasks": []})
        s["tasks"].append(t)
        if s["name"] is None and t["sprint_name"]:
            s["name"] = t["sprint_name"]
    for s in sprints.values():
        s["tasks"].sort(key=lambda t: t["task"])
        live = [t for t in s["tasks"] if t["state"] != "cancelled"]
        s["open"] = [t for t in live if t["state"] in OPEN_STATES]
        s["closed"] = not s["open"]
        s["label"] = "S%03d_%s" % (s["n"], s["name"]) if s["name"] else "S%03d" % s["n"]
        themes = [t["theme"] for t in s["tasks"] if t["theme"]]
        s["theme"] = themes[0] if themes else next(
            (t["summary"] for t in s["tasks"] if t["summary"]), "\u2014")
        created = sorted(t["created"] for t in s["tasks"] if t["created"])
        updated = sorted(t["updated"] for t in s["tasks"] if t["updated"])
        s["start"] = created[0] if created else None
        s["end"] = (updated[-1] if updated else None) if s["closed"] else None
        s["done"] = sum(1 for t in live if t["state"] == "done")
        s["total"] = len(live)
    return sprints


# ---------------------------------------------------------------------------
# block content
# ---------------------------------------------------------------------------

def cell(text):
    return text.replace("|", "\\|").replace("\n", " ")


def table(header, rows):
    out = ["| %s |" % " | ".join(header), "|%s|" % "|".join("---" for _ in header)]
    out += ["| %s |" % " | ".join(cell(c) for c in r) for r in rows]
    return out


def history_row(s, shorten=False):
    dates = "\u2014"
    if s["start"]:
        dates = "%s \u2192 %s" % (s["start"], s["end"] or "")
        dates = dates.rstrip()
    theme = ("closed; see `tasks/S%03d.*`" % s["n"]) if shorten else s["theme"]
    return ["`%s`" % s["label"], dates, "%d/%d" % (s["done"], s["total"]), theme]


HISTORY_HEADER = ("Sprint", "Dates", "Tasks", "Theme")


def plan_blocks(sprints, tasks, cfg):
    open_sprints = sorted((s for s in sprints.values() if not s["closed"]),
                          key=lambda s: -s["n"])
    closed = sorted((s for s in sprints.values() if s["closed"]), key=lambda s: -s["n"])
    finished = [s for s in closed if s["total"]]     # an all-cancelled sprint finished nothing
    if open_sprints:
        cur = open_sprints[0]
        current = "**`%s`** \u2014 %s" % (cur["label"], cur["theme"])
    elif closed:
        current = "**None open.** Last closed: `%s`." % (finished or closed)[0]["label"]
    else:
        current = "**None open.**"
    rows = [["`%s`" % t["id"], t["state"], t["summary"]]
            for s in open_sprints for t in s["open"]]
    in_flight = table(("Task", "Status", "Notes"), rows) if rows else ["Nothing in flight."]
    rec = finished[:cfg["recent_sprints"]]
    recent = table(("Sprint", "Tasks", "What"), [
        ["`%s`" % s["label"], "%d/%d" % (s["done"], s["total"]), s["theme"]] for s in rec]) \
        if rec else ["Nothing completed yet."]
    attn = []
    for s in open_sprints + closed:
        for t in s["tasks"]:
            if t["attention"] and t["state"] in OPEN_STATES:
                attn.append("- `%s` \u2014 %s" % (t["id"], t["attention"]))
    return {
        "plan-current-sprint": [current],
        "plan-in-flight": in_flight,
        "plan-recently-completed": recent,
        "plan-attention": attn or ["Nothing needs the owner's attention."],
    }


def history_lines(sprints, rolled, cfg, has_archive_rows):
    order = sorted(sprints, reverse=(cfg["sprint_order"] == "desc"))
    rows = []
    for n in order:
        s = sprints[n]
        if cfg["rolloff"] == "archive" and n in rolled:
            continue
        rows.append(history_row(s, shorten=(cfg["rolloff"] == "shorten" and n in rolled)))
    lines = table(HISTORY_HEADER, rows) if rows else ["No sprints yet."]
    if has_archive_rows:
        lines += ["", "Earlier sprints: see `archive/30.ROADMAP.archive.md`."]
    return lines


# ---------------------------------------------------------------------------
# markers
# ---------------------------------------------------------------------------

def block_re(bid):
    return re.compile("(" + START_RE % bid + ")(.*?)(" + END_RE % bid + ")", re.S)


def check_markers(text, where):
    """Every marker must be a known id, paired, and used once."""
    seen = {}
    for m in ANY_MARKER.finditer(text):
        bid, kind = m.group(1), m.group(2)
        if bid not in BLOCK_IDS:
            raise Refusal("%s: unknown block id GENERATED:%s" % (where, bid))
        seen.setdefault(bid, []).append(kind)
    for bid, kinds in seen.items():
        if kinds != ["START", "END"]:
            raise Refusal("%s: GENERATED:%s markers must be one START then one END "
                          "(found %s)" % (where, bid, " ".join(kinds)))
    return seen


def put(text, bid, lines):
    """Replace the content of block `bid`, if its markers exist."""
    if not re.search(START_RE % bid, text):
        return text
    nl = "\r\n" if "\r\n" in text else "\n"
    body = lines[0] if bid in INLINE_IDS else nl + nl.join(lines) + nl
    return block_re(bid).sub(lambda m: m.group(1) + body + m.group(3), text, count=1)


def counted_size(text):
    """Bytes of the file with its inline size blocks emptied."""
    return len(block_re("size").sub(lambda m: m.group(1) + m.group(3), text).encode("utf-8"))


def archive_rows(text):
    """{sprint number: row text} parsed from an existing archive block."""
    m = block_re("roadmap-archive").search(text or "")
    rows = {}
    if m:
        for line in m.group(2).splitlines():
            rm = re.match(r"^\|\s*`S(\d{3})_", line)
            if rm:
                rows[int(rm.group(1))] = line
    return rows


ARCHIVE_NEW = """# Roadmap archive

Closed sprint rows that left `30.ROADMAP.md` to keep it inside its size budget.
Generated by `scripts/ai_index.py`: never edit between the markers, and a row
is never removed by hand. Full detail stays in `tasks/` and git.

{start}
{end}
"""


# ---------------------------------------------------------------------------
# the whole run
# ---------------------------------------------------------------------------

def read(path):
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8", newline="") as fh:
        return fh.read()


def generate_all(repo, root, cfg_all):
    """(files, notes): files is {relative path: new text} for every file that
    needs its content (changed or not); notes are warnings and errors."""
    cfg = cfg_all["index"]
    notes = {"warn": [], "error": []}
    tasks, warnings = read_briefs(root, cfg)
    for w in warnings:
        notes["error" if cfg["strict"] else "warn"].append(w)
    sprints = build_sprints(tasks)
    files = {}

    # -- plan
    plan_path = os.path.join(root, PLAN)
    plan = read(plan_path)
    if plan is not None:
        check_markers(plan, PLAN)
        for bid, lines in plan_blocks(sprints, tasks, cfg).items():
            plan = put(plan, bid, lines)
        files[plan_path] = plan

    # -- roadmap (and its archive)
    road_path = os.path.join(root, ROADMAP)
    arch_path = os.path.join(root, ARCHIVE)
    road = read(road_path)
    arch = read(arch_path)
    if arch is not None:
        check_markers(arch, ARCHIVE)
    if road is not None:
        check_markers(road, ROADMAP)
        if re.search(START_RE % "roadmap-sprint-history", road):
            old_arch = archive_rows(arch)
            rolled = {n for n in old_arch if n in sprints and sprints[n]["closed"]}
            rolled |= {n for n in old_arch if n not in sprints}   # legacy rows stay
            budget = cfg["roadmap_budget_bytes"]
            while True:
                has_rows = cfg["rolloff"] == "archive" and (bool(rolled) or bool(
                    arch and re.search(r"^\|\s*`?S\d{3}_", arch, re.M)))
                text = put(road, "roadmap-sprint-history",
                           history_lines(sprints, rolled, cfg, has_rows))
                if not budget or cfg["rolloff"] == "off" or counted_size(text) <= budget:
                    break
                cand = sorted(n for n, s in sprints.items() if s["closed"] and n not in rolled)
                if not cand:
                    break
                rolled.add(cand[0])
            road = text
            if cfg["rolloff"] == "archive" and rolled:
                rows = []
                for n in sorted(rolled, reverse=(cfg["sprint_order"] == "desc")):
                    if n in sprints:
                        rows.append(history_row(sprints[n]))
                lines = table(HISTORY_HEADER, rows)
                for n in sorted(old_arch, reverse=(cfg["sprint_order"] == "desc")):
                    if n not in sprints:              # no brief left: keep its row
                        lines.append(old_arch[n])
                if arch is None:
                    arch = ARCHIVE_NEW.format(start="<!-- GENERATED:roadmap-archive START -->",
                                              end="<!-- GENERATED:roadmap-archive END -->")
                arch = put(arch, "roadmap-archive", lines)
                files[arch_path] = arch
            elif arch is not None:
                files[arch_path] = arch
        files[road_path] = road

    # -- the inline blocks, last, so they describe the final text
    stamps = sorted(t["updated"] for t in tasks if t["updated"])
    last = stamps[-1] if stamps else "none yet"
    for path in list(files):
        text = put(files[path], "last-updated", [last])
        text = put(text, "size", ["{:,}".format(counted_size(text))])
        files[path] = text

    for path, key in ((plan_path, "plan_budget_bytes"), (road_path, "roadmap_budget_bytes")):
        budget = cfg[key]
        if budget and path in files and counted_size(files[path]) > budget:
            notes["error"].append("%s is %s bytes counted, over its %s-byte budget%s" % (
                os.path.relpath(path, repo), "{:,}".format(counted_size(files[path])),
                "{:,}".format(budget),
                "; nothing is left to roll off" if path == road_path else
                "; shorten the hand-written parts"))
    return files, notes


def render_diff(path, old, new, repo):
    rel = os.path.relpath(path, repo)
    return "".join(difflib.unified_diff(
        (old or "").splitlines(True), new.splitlines(True),
        "a/" + rel, "b/" + rel))


def cmd_generate(repo, root, cfg, dry):
    files, notes = generate_all(repo, root, cfg)
    changed = 0
    for path, new in sorted(files.items()):
        old = read(path)
        if old == new:
            continue
        changed += 1
        if dry:
            sys.stdout.write(render_diff(path, old, new, repo))
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="") as fh:
                fh.write(new)
            print("wrote %s" % os.path.relpath(path, repo))
    for w in notes["warn"]:
        say("warning: " + w)
    for e in notes["error"]:
        say("error: " + e)
    if not changed:
        print("up to date")
    return 1 if notes["error"] else 0


SHOW_IDS = ("plan-current-sprint", "plan-in-flight", "plan-recently-completed",
            "plan-attention", "roadmap-sprint-history", "last-updated")
ATTENTION_WORDS = ("plan approval", "close sign-off", "decision", "credential")


def view_blocks(root, cfg_all):
    """{block id: lines} for every block `show` prints, from the briefs alone.

    The same functions `generate` uses; the history table carries every
    sprint (a view has no size budget, so nothing rolls off)."""
    cfg = cfg_all["index"]
    tasks, warnings = read_briefs(root, cfg)
    sprints = build_sprints(tasks)
    blocks = plan_blocks(sprints, tasks, cfg)
    blocks["roadmap-sprint-history"] = history_lines(sprints, set(), cfg, False)
    stamps = sorted(t["updated"] for t in tasks if t["updated"])
    blocks["last-updated"] = [stamps[-1] if stamps else "none yet"]
    return blocks, warnings


def cmd_show(root, cfg, wanted, fmt):
    unknown = [b for b in wanted if b not in SHOW_IDS]
    if unknown:
        raise Refusal("unknown block %s; show prints: %s" % (", ".join(unknown), ", ".join(SHOW_IDS)))
    blocks, warnings = view_blocks(root, cfg)
    ids = list(wanted) or list(SHOW_IDS)
    for w in warnings:
        say("warning: " + w)
    if fmt == "json":
        print(json.dumps({b: "\n".join(blocks[b]) for b in ids}, indent=2, ensure_ascii=False))
    elif len(ids) == 1:
        print("\n".join(blocks[ids[0]]))
    else:
        out = []
        for b in ids:
            out += ["<!-- %s -->" % b, ""] + blocks[b] + [""]
        print("\n".join(out).rstrip("\n"))
    return 0


def has_markers(root):
    """True when the plan, the roadmap or the archive carries any marker."""
    for name in (PLAN, ROADMAP, ARCHIVE):
        text = read(os.path.join(root, name))
        if text and ANY_MARKER.search(text):
            return True
    return False


def check_briefs(root, cfg):
    """View-mode check: every brief readable, its summary within the limit,
    its Owner attention a known word. Returns the error lines."""
    errors = []
    tdir = os.path.join(root, "tasks")
    if not os.path.isdir(tdir):
        return errors
    limit = cfg["summary_max_chars"]
    for name in sorted(os.listdir(tdir)):
        if not BRIEF_RE.match(name) or any(fnmatch.fnmatch(name, p) for p in cfg["ignore"]):
            continue
        path = os.path.join(tdir, name)
        brief, why = parse_brief(path, name, cfg)
        if brief is None:
            errors.append("%s: %s" % (name, why))
            continue
        fields = {}
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh.read().splitlines()[:60]:
                if line.startswith("## "):
                    break
                fm = FIELD_RE.match(line)
                if fm and fm.group(1) not in fields:
                    fields[fm.group(1)] = fm.group(2)
        summary = fields.get("Summary", "").strip()
        if summary and not summary.startswith("<!--") and len(summary) > limit:
            errors.append("%s: **Summary** is %d characters, over %d" % (name, len(summary), limit))
        attn = re.sub(r"[*`]", "", fields.get("Owner attention", "")).strip().lower()
        if attn and not attn.startswith("<!--") and not attn.startswith("none") \
                and not any(attn.startswith(w) for w in ATTENTION_WORDS):
            errors.append("%s: **Owner attention** %r starts with none or one of: %s"
                          % (name, fields.get("Owner attention"), ", ".join(ATTENTION_WORDS)))
    return errors


def cmd_check(repo, root, cfg):
    if not has_markers(root):
        # View mode (or hand-written): nothing generated is committed, so the
        # briefs are what can be wrong. A missing status no longer passes.
        errors = check_briefs(root, cfg["index"])
        for e in errors:
            say("error: " + e)
        if errors:
            say("view mode (no GENERATED markers): %d brief(s) fail; fix the brief" % len(errors))
            return 1
        print("ai_index: view mode, every brief is readable (`ai_index.py show` prints the summaries)")
        return 0
    files, notes = generate_all(repo, root, cfg)
    stale = []
    for path, new in sorted(files.items()):
        old = read(path)
        if old != new:
            stale.append(path)
            sys.stdout.write(render_diff(path, old, new, repo))
    for w in notes["warn"]:
        say("warning: " + w)
    for e in notes["error"]:
        say("error: " + e)
    if stale:
        say("stale generated sections in: %s. Run `ai_index.py generate` and commit "
            "the result; never edit between the GENERATED markers."
            % ", ".join(os.path.relpath(p, repo) for p in stale))
    if not files:
        say("nothing to check: no 20.PLAN.md or 30.ROADMAP.md under %s" % root)
    if not stale and not notes["error"]:
        print("ai_index: generated sections are current")
    return 1 if (stale or notes["error"]) else 0


# ---------------------------------------------------------------------------
# repair: conflict hunks inside generated blocks
# ---------------------------------------------------------------------------

INLINE_BLOCK = re.compile(r"(<!-- GENERATED:(?:%s) START -->).*?(<!-- GENERATED:(?:%s) END -->)"
                          % ("|".join(INLINE_IDS), "|".join(INLINE_IDS)))


def resolve_conflicts(text):
    """(new text, hunks resolved) or raises Refusal naming the first hunk that is
    not wholly inside a generated block. The resolved text keeps the first side."""
    lines = text.splitlines(True)
    out, i, depth_id, resolved = [], 0, None, 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("<<<<<<< "):
            j, mid, base, end = i + 1, None, None, None
            while j < len(lines):
                if lines[j].startswith("||||||| ") and mid is None:
                    base = j
                elif lines[j].startswith("=======") and mid is None:
                    mid = j
                elif lines[j].startswith(">>>>>>> "):
                    end = j
                    break
                j += 1
            if mid is None or end is None:
                raise Refusal("line %d: unterminated conflict" % (i + 1))
            ours = lines[i + 1:(base if base is not None else mid)]
            theirs = lines[mid + 1:end]
            joined = "".join(ours + theirs)
            if any(m.group(1) not in INLINE_IDS for m in ANY_MARKER.finditer(joined)):
                raise Refusal("line %d: the conflict contains GENERATED markers" % (i + 1))
            if depth_id is not None:
                ok = True                       # inside a block: any text will do
            else:                               # outside: only inline blocks may differ
                norm = lambda ls: [INLINE_BLOCK.sub(r"\1\2", l) for l in ls]
                ok = norm(ours) == norm(theirs) and any(INLINE_BLOCK.search(l) for l in ours + theirs)
            if not ok:
                raise Refusal("line %d: the conflict is outside the generated blocks" % (i + 1))
            out += ours
            resolved += 1
            i = end + 1
            continue
        for m in ANY_MARKER.finditer(line):
            if m.group(1) in INLINE_IDS:
                continue
            depth_id = m.group(1) if m.group(2) == "START" else None
        out.append(line)
        i += 1
    return "".join(out), resolved


def conflicted_files(repo):
    try:
        res = subprocess.run(["git", "-C", repo, "diff", "--name-only", "--diff-filter=U"],
                             capture_output=True, text=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        return []
    return [os.path.join(repo, p) for p in res.stdout.split()]


def cmd_repair(repo, root, cfg, paths):
    targets = [os.path.abspath(p) for p in paths] if paths else [
        p for p in conflicted_files(repo)
        if os.path.abspath(p).startswith(os.path.abspath(root) + os.sep)]
    new_text, total = {}, 0
    for p in targets:
        text = read(p)
        if text is None or "<<<<<<< " not in text:
            continue
        try:
            new_text[p], n = resolve_conflicts(text)
        except Refusal as exc:
            say("needs judgement: %s: %s" % (os.path.relpath(p, repo), exc))
            say("nothing was changed; resolve it by hand or escalate")
            return 3
        total += n
    for p, text in new_text.items():
        with open(p, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
    rc = cmd_generate(repo, root, cfg, False)
    print("repair: %d hunk(s) in %d file(s) resolved by regenerating" % (total, len(new_text)))
    if os.path.isdir(os.path.join(repo, ".git")) and new_text:
        print("next: git add the files, then continue the rebase")
    return rc


# ---------------------------------------------------------------------------
# adopt: add the markers to a hand-written plan and roadmap
# ---------------------------------------------------------------------------

PLAN_SECTIONS = (            # heading, block id
    ("## Current sprint", "plan-current-sprint"),
    ("## In flight", "plan-in-flight"),
    ("## Recently completed", "plan-recently-completed"),
    ("## Needs your attention", "plan-attention"),
)


def wrap_section(text, heading, bid, notes):
    """Put the block markers under `heading`, replacing the section's body.
    Returns (new text, old body or None)."""
    m = re.search(r"^%s[ \t]*\r?\n" % re.escape(heading), text, re.M)
    if not m:
        notes.append("no %r heading: block %s not added" % (heading, bid))
        return text, None
    if re.search(START_RE % bid, text):
        return text, None
    start = m.end()
    nxt = re.search(r"^## ", text[start:], re.M)
    end = start + nxt.start() if nxt else len(text)
    old = text[start:end]
    nl = "\r\n" if "\r\n" in text else "\n"
    new = nl + "<!-- GENERATED:%s START -->%s<!-- GENERATED:%s END -->%s%s" % (
        bid, nl, bid, nl, nl)
    return text[:start] + new + text[end:], old


def cmd_adopt(repo, root, cfg, write):
    notes, report, changed = [], [], {}
    plan_path, road_path, arch_path = (os.path.join(root, x) for x in (PLAN, ROADMAP, ARCHIVE))
    plan, road = read(plan_path), read(road_path)
    tasks, _ = read_briefs(root, cfg["index"])
    sprints = build_sprints(tasks)
    if plan is not None:
        for heading, bid in PLAN_SECTIONS:
            plan, old = wrap_section(plan, heading, bid, notes)
            if old is not None and old.strip() and not is_pointer(old, bid):
                report.append("%s: section %r had hand-written text that the generator "
                              "replaces (git keeps it):\n%s" % (PLAN, heading, old.rstrip()))
        if re.search(r"^Last updated:.*$", plan, re.M) and "GENERATED:last-updated" not in plan:
            plan = re.sub(r"^(Last updated: ).*?(\.?)[ \t]*$",
                          lambda m: m.group(1) + "<!-- GENERATED:last-updated START -->"
                          "x<!-- GENERATED:last-updated END -->" + m.group(2),
                          plan, count=1, flags=re.M)
        changed[plan_path] = plan
    legacy = []
    if road is not None and "GENERATED:roadmap-sprint-history" not in road:
        m = re.search(r"^## Sprint history[ \t]*\r?\n", road, re.M)
        if not m:
            notes.append("no '## Sprint history' heading: roadmap block not added")
        else:
            start = m.end()
            nxt = re.search(r"^## ", road[start:], re.M)
            end = start + nxt.start() if nxt else len(road)
            body = road[start:end]
            keep, rows = [], []
            for line in body.splitlines():
                rm = re.match(r"^\|\s*`?S(\d{3})_", line)
                if rm:
                    (legacy if int(rm.group(1)) not in sprints else rows).append(line)
                elif re.match(r"^\|[\s:|-]+\|\s*$", line) or re.match(r"^\|\s*Sprint\b", line):
                    continue
                else:
                    keep.append(line)
            nl = "\r\n" if "\r\n" in road else "\n"
            block = ("<!-- GENERATED:roadmap-sprint-history START -->" + nl +
                     "<!-- GENERATED:roadmap-sprint-history END -->" + nl)
            intro = nl.join(keep).strip()
            road = road[:start] + nl + (intro + nl + nl if intro else "") + block + nl + road[end:]
            report.append("%s: the sprint table is now generated; %d row(s) match briefs and "
                          "are replaced, %d row(s) have no brief and move to %s"
                          % (ROADMAP, len(rows), len(legacy), ARCHIVE))
            changed[road_path] = road
    if legacy:
        header = ("# Roadmap archive\n\nSprint rows written by hand before the generator, "
                  "kept as they were.\n\n## Hand-written rows\n\n"
                  + "\n".join(["| Sprint | Dates | Commits | Theme |", "|---|---|---|---|"] + legacy)
                  + "\n\n## Generated rows\n\n<!-- GENERATED:roadmap-archive START -->\n"
                  "<!-- GENERATED:roadmap-archive END -->\n")
        if read(arch_path) is None:
            changed[arch_path] = header
        else:
            notes.append("%s exists: add these rows to it by hand:\n%s" % (ARCHIVE, "\n".join(legacy)))
    for r in report:
        print(r)
    for n in notes:
        say("note: " + n)
    if not changed:
        print("nothing to adopt")
        return 0
    if not write:
        print("dry run: %d file(s) would get markers; run `adopt --write`, then `generate`"
              % len(changed))
        return 0
    for p, text in changed.items():
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
        print("wrote %s" % os.path.relpath(p, repo))
    return cmd_generate(repo, root, cfg, False)


POINTER = "Not committed: `python3 %s show %s` prints it from the briefs."
POINTER_DEFAULT = "scripts/ai_index.py"


def script_path(repo):
    """The running script's path relative to repo (forward slashes) when it lies inside it, else None."""
    me, base = os.path.realpath(__file__), os.path.realpath(repo)
    try:
        if os.path.commonpath([me, base]) == base:
            return os.path.relpath(me, base).replace(os.sep, "/")
    except ValueError:
        pass
    return None


def pointer(repo, bid):
    return POINTER % (script_path(repo) or POINTER_DEFAULT, bid)


def is_pointer(line, bid):
    return re.fullmatch(r"Not committed: `python3 (?:[^\s`]*/)?ai_index\.py show %s` prints it from the briefs\."
                        % re.escape(bid), line.strip()) is not None


def point_section(text, heading, bid, notes, repo):
    """Replace a section's body with the pointer line. (new text, old body)."""
    m = re.search(r"^%s[ \t]*\r?\n" % re.escape(heading), text, re.M)
    if not m:
        notes.append("no %r heading: no pointer for %s" % (heading, bid))
        return text, None
    start = m.end()
    nxt = re.search(r"^## ", text[start:], re.M)
    end = start + nxt.start() if nxt else len(text)
    old = text[start:end]
    if script_path(repo) is None and is_pointer(old, bid):
        return text, None  # a script outside the repo does not know the right path: keep it
    nl = "\r\n" if "\r\n" in text else "\n"
    new = nl + pointer(repo, bid) + nl + nl
    if old.strip() == pointer(repo, bid):
        return text, None
    return text[:start] + new + text[end:], old


def cmd_adopt_view(repo, root, cfg, write):
    """Move a hand-written plan and roadmap to view mode: pointer lines, no markers."""
    plan_path, road_path, arch_path = (os.path.join(root, x) for x in (PLAN, ROADMAP, ARCHIVE))
    plan, road = read(plan_path), read(road_path)
    for text, name in ((plan, PLAN), (road, ROADMAP)):
        if text and ANY_MARKER.search(text):
            raise Refusal("%s carries GENERATED markers (committed blocks); remove them by "
                          "hand first, then run adopt --view" % name)
    tasks, _ = read_briefs(root, cfg["index"])
    sprints = build_sprints(tasks)
    notes, report, changed, legacy = [], [], {}, []
    if plan is not None:
        new = plan
        for heading, bid in PLAN_SECTIONS:
            new, old = point_section(new, heading, bid, notes, repo)
            if old is not None and old.strip() and not is_pointer(old, bid):
                report.append("%s: section %r had hand-written text; `show %s` replaces it "
                              "(git keeps it):\n%s" % (PLAN, heading, bid, old.rstrip()))
        lu = re.search(r"^Last updated:.*\r?\n", new, re.M)
        if lu:
            report.append("%s: removed the hand-written line %r (a view has no date to "
                          "keep current)" % (PLAN, lu.group(0).strip()))
            new = new[:lu.start()] + new[lu.end():]
        if new != plan:
            changed[plan_path] = new
    if road is not None:
        m = re.search(r"^## Sprint history[ \t]*\r?\n", road, re.M)
        if not m:
            notes.append("no '## Sprint history' heading: roadmap left as it is")
        else:
            start = m.end()
            nxt = re.search(r"^## ", road[start:], re.M)
            end = start + nxt.start() if nxt else len(road)
            keep, rows, have = [], 0, None
            for line in road[start:end].splitlines():
                rm = re.match(r"^\|\s*`?S(\d{3})_", line)
                if rm:
                    if int(rm.group(1)) in sprints:
                        rows += 1
                    else:
                        legacy.append(line)
                elif re.match(r"^\|[\s:|-]+\|\s*$", line) or re.match(r"^\|\s*Sprint\b", line):
                    continue
                elif is_pointer(line, "roadmap-sprint-history"):
                    have = line.strip()
                else:
                    keep.append(line)
            nl = "\r\n" if "\r\n" in road else "\n"
            intro = nl.join(keep).strip()
            new = road[:start] + nl + (intro + nl + nl if intro else "") + \
                (have if have and script_path(repo) is None else pointer(repo, "roadmap-sprint-history")) \
                + nl + nl + road[end:]
            if new != road:
                report.append("%s: the sprint table is now shown, not committed; %d row(s) "
                              "match briefs, %d row(s) have no brief and move to %s"
                              % (ROADMAP, rows, len(legacy), ARCHIVE))
                changed[road_path] = new
    if legacy:
        if read(arch_path) is None:
            changed[arch_path] = ("# Roadmap archive\n\nSprint rows written by hand before the "
                                  "view, kept as they were.\n\n## Hand-written rows\n\n"
                                  + "\n".join(["| Sprint | Dates | Commits | Theme |",
                                               "|---|---|---|---|"] + legacy) + "\n")
        else:
            notes.append("%s exists: add these rows to it by hand:\n%s" % (ARCHIVE, "\n".join(legacy)))
    for r in report:
        print(r)
    for n in notes:
        say("note: " + n)
    if not changed:
        print("nothing to adopt")
        return 0
    if not write:
        print("dry run: %d file(s) would change; run `adopt --view --write`" % len(changed))
        return 0
    for path, text in changed.items():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
        print("wrote %s" % os.path.relpath(path, repo))
    return cmd_check(repo, root, cfg)


# ---------------------------------------------------------------------------

def main(argv=None):
    ap = argparse.ArgumentParser(prog="ai_index.py", description=__doc__.split("\n\n")[0])
    ap.add_argument("command", choices=("show", "generate", "check", "repair", "adopt"))
    ap.add_argument("files", nargs="*", help="repair: the files to resolve; show: the blocks")
    ap.add_argument("--repo", default=".")
    ap.add_argument("--root")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--view", action="store_true", help="adopt: view mode, no markers")
    ap.add_argument("--format", choices=("md", "json"), default="md", help="show: output")
    args = ap.parse_args(argv)
    try:
        repo = os.path.abspath(args.repo)
        kind = tracker(repo)
        if kind != "files":
            say("not applicable: tracker = %s (the forge holds the plan)" % kind)
            return 2
        root = os.path.join(repo, layout_root(repo, args.root))
        if not os.path.isdir(root):
            raise Refusal("no .ai layer at %s" % root)
        cfg = load_config(repo)
        if args.command == "show":
            return cmd_show(root, cfg, args.files, args.format)
        if args.command == "generate":
            return cmd_generate(repo, root, cfg, args.dry_run)
        if args.command == "check":
            return cmd_check(repo, root, cfg)
        if args.command == "repair":
            return cmd_repair(repo, root, cfg, args.files)
        if args.view:
            return cmd_adopt_view(repo, root, cfg, args.write)
        return cmd_adopt(repo, root, cfg, args.write)
    except Refusal as exc:
        say(str(exc))
        return 2


if __name__ == "__main__":
    sys.exit(main())

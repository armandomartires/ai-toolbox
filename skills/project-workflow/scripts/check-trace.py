#!/usr/bin/env python3
"""Check that a decomposition traces: task criteria to a design brief's AC ids.

A design brief's `## Acceptance criteria` table has one row per criterion: an
id (AC-1, AC-2, ...), a checkable statement, a priority (must, should or
later) and how it is measured (skills/project-workflow/schemas/design.md,
ADR-0069). Task briefs written by the decompose step
(references/decompose.md) end each criterion of their `## Acceptance criteria`
with a parenthetical of ids, `(AC-1)` or `(AC-1, AC-3)`; indented continuation
lines belong to the criterion before them. Only that trailing parenthetical
counts: an id elsewhere in the line does not, and a range ("AC-1..AC-3") is
not supported, so write each id. This check fails when:

  - a task criterion cites an AC id the brief does not define;
  - a `must` AC is cited by no task;
  - the brief has no AC table, a duplicate id, a row whose first cell looks
    like an AC id but does not parse, or a row whose priority is not must,
    should or later (bold or backticked ids in the table are accepted).

A `should` or `later` AC that no task cites passes: decompose either tasks it
or lists it in 30.ROADMAP.md, which this check does not read. A task criterion
that cites nothing is reported as a note, not a failure.

Usage: check-trace.py <brief> <task-brief-or-directory>...

A directory is searched recursively for *.md files; only those that name the
brief (its path or its file name, as a whole token: cache-brief.md is not
named by big-cache-brief.md) and hold an `## Acceptance criteria` section
count, so a directory of unrelated tasks (`.ai/tasks/`) can be given whole.
A file named explicitly always counts; a file in a directory that is not
UTF-8 is skipped with a note.

Exit 0 traces, 1 does not, 2 bad usage or an unreadable file. Proves that the
ids line up, never that a criterion is met or well written. Standard library
only; Python 3.8+.

Owner: skills/project-workflow/scripts/. Tests: tests/test-decompose.sh.
"""
import os
import re
import sys

AC_ID = re.compile(r"\bAC-\d+\b")
TRAILING = re.compile(r"\(\s*(AC-\d+(?:\s*,\s*AC-\d+)*)\s*\)\s*\.?\s*$")
AC_LIKE = re.compile(r"^ac[-_ ]?\d", re.I)
PRIORITIES = ("must", "should", "later")
SECTION = "## Acceptance criteria"
CHECKBOX = re.compile(r"^\s*[-*]\s+\[[ xX]\]\s+(.*)$")


def read(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError) as exc:
        sys.stderr.write("check-trace.py: cannot read %s: %s\n" % (path, exc))
        raise SystemExit(2)


def section(text, heading):
    """The lines under `heading` up to the next `## ` heading, or None.
    Fenced code is skipped so an example table is not read as the real one."""
    out, inside, found, fenced = [], False, False, False
    for line in text.split("\n"):
        if re.match(r"^\s*(```|~~~)", line):
            fenced = not fenced
            continue
        if fenced:
            continue
        if re.match(r"^## \S", line):
            if inside:
                break
            inside = line.strip() == heading
            found = found or inside
            continue
        if inside:
            out.append(line)
    return out if found else None


def brief_criteria(text):
    """([(id, priority)], [problems]) from the brief's criteria table."""
    lines = section(text, SECTION)
    if lines is None:
        return [], ["the brief has no '%s' section" % SECTION]
    rows, problems, seen = [], [], set()
    for line in lines:
        s = line.strip()
        if not s.startswith("|"):
            continue
        cells = [c.strip() for c in s.strip("|").split("|")]
        first = cells[0].strip("*`_ ") if cells else ""
        if AC_LIKE.match(first) and not re.fullmatch(r"AC-\d+", first):
            problems.append("table row id %r does not parse: write AC-<number>"
                            % cells[0])
            continue
        if not re.fullmatch(r"AC-\d+", first):
            continue  # the header, the rule line and the empty skeleton row
        ac = first
        prio = cells[2].lower() if len(cells) > 2 else ""
        if ac in seen:
            problems.append("%s is defined twice in the brief" % ac)
            continue
        seen.add(ac)
        if prio not in PRIORITIES:
            problems.append("%s has priority %r: must be one of %s"
                            % (ac, cells[2] if len(cells) > 2 else "",
                               ", ".join(PRIORITIES)))
            continue
        rows.append((ac, prio))
    if not rows and not problems:
        problems.append("the brief's '%s' table has no AC-n row" % SECTION)
    return rows, problems


def task_criteria(text):
    """[(criterion, [AC ids])] for each checkbox item of the task's criteria.
    Indented continuation lines are joined into the item; only a trailing
    `(AC-n, ...)` counts."""
    items, current = [], None
    for line in section(text, SECTION) or []:
        m = CHECKBOX.match(line)
        if m:
            current = [m.group(1).strip()]
            items.append(current)
        elif current is not None and line.strip() and line[:1] in (" ", "\t") \
                and not re.match(r"^\s*[-*]\s", line):
            current.append(line.strip())
        else:
            current = None
    out = []
    for parts in items:
        item = " ".join(parts)
        m = TRAILING.search(item)
        out.append((item, AC_ID.findall(m.group(1)) if m else []))
    return out


def names_token(body, key):
    """True when `key` (a path or file name) appears in `body` as a whole
    token, not inside a longer name."""
    return re.search(r"(?<![\w.-])" + re.escape(key) + r"(?![\w-])", body) is not None


def collect_tasks(brief, targets, notes):
    """[path] of the task briefs named by `targets`; skips go to `notes`."""
    key_path = brief.replace(os.sep, "/")
    key_name = os.path.basename(brief)
    found, seen = [], set()
    for target in targets:
        if os.path.isdir(target):
            for dirpath, _d, names in os.walk(target):
                for name in sorted(names):
                    if not name.endswith(".md"):
                        continue
                    path = os.path.join(dirpath, name)
                    try:
                        with open(path, encoding="utf-8") as fh:
                            body = fh.read()
                    except (OSError, UnicodeDecodeError) as exc:
                        notes.append("%s: skipped, cannot read it as UTF-8: %s" % (path, exc))
                        continue
                    if section(body, SECTION) is None:
                        continue
                    flat = body.replace(os.sep, "/")
                    if not names_token(flat, key_path) and not names_token(flat, key_name):
                        continue
                    if path not in seen:
                        seen.add(path)
                        found.append(path)
        elif os.path.isfile(target):
            if target not in seen:
                seen.add(target)
                found.append(target)
        else:
            sys.stderr.write("check-trace.py: not a file or directory: %s\n" % target)
            raise SystemExit(2)
    return found


def main(argv):
    args = [a for a in argv if a not in ("-h", "--help")]
    if len(args) != len(argv):
        print(__doc__.strip())
        return 0
    if len(args) < 2:
        sys.stderr.write("usage: check-trace.py <brief> <task-brief-or-directory>...\n")
        return 2
    brief, targets = args[0], args[1:]
    if not os.path.isfile(brief):
        sys.stderr.write("check-trace.py: cannot read brief: %s\n" % brief)
        return 2

    rows, problems = brief_criteria(read(brief))
    failures = ["brief: " + p for p in problems]
    known = dict(rows)
    cited = {}
    notes = []
    tasks = collect_tasks(brief, targets, notes)
    for path in tasks:
        crits = task_criteria(read(path))
        if not crits:
            notes.append("%s: no criterion lines under '%s'" % (path, SECTION))
        for text, ids in crits:
            if not ids:
                notes.append("%s: criterion cites no AC id: %s" % (path, text[:70]))
            for ac in ids:
                if ac not in known:
                    failures.append("%s: criterion cites %s, which the brief does not define: %s"
                                    % (path, ac, text[:70]))
                else:
                    cited.setdefault(ac, []).append(path)
    for ac, prio in rows:
        if prio == "must" and ac not in cited:
            failures.append("must %s is cited by no task criterion" % ac)

    musts = [a for a, p in rows if p == "must"]
    print("check-trace: %s: %d AC (%d must), %d task brief(s)"
          % (brief, len(rows), len(musts), len(tasks)))
    for n in notes:
        print("note: " + n)
    for f in failures:
        print("FAIL: " + f)
    if failures:
        print("check-trace: %d problem(s)" % len(failures))
        return 1
    print("check-trace: ok -- every task criterion cites a defined AC and every must is covered")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Schema parser, renderer and checker for planning artifacts (ADR-0027).

The schema file owns an artifact's shape; this module owns how a schema is
read. new-artifact.sh renders through it, check-artifact.sh checks through it.
--guidance changes only the prose inside <!-- FILL: ... --> comments, so the
rendered body is identical at every level. Standard library only.

Owner: skills/project-workflow/scripts/artifact_lib.py. project-migration
holds a byte-identical copy written by scripts/sync-artifact-engine.sh (B-036).
"""
import datetime
import os
import re
import sys

LEVELS = ["terse", "standard", "explicit", "literal"]
HEADING = re.compile(r"^#{2,6} \S")
FENCE = re.compile(r"^\s*(```|~~~)")
PLACEHOLDER = re.compile(r"\{([a-z_]+)\}")
# A surviving generator marker: the emitted comment form, not prose that
# names it (fixtures/incomplete-task.md discusses it).
LEFTOVER = re.compile(r"<!--\s*FILL:")
# A marker inside an inline code span is being shown, not left behind.
SHOWN = re.compile(r"`[^`]*<!--\s*FILL:[^`]*`")
# The states a lockable artifact (a design brief) may be in: empty or accepted.
LOCK_STATES = ("", "accepted")
ISO_DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def die(msg):
    sys.stderr.write("artifact_lib: %s\n" % msg)
    raise SystemExit(2)


def trim(lines):
    """Drop leading and trailing blank lines, keeping interior ones."""
    out = list(lines)
    while out and not out[0].strip():
        out.pop(0)
    while out and not out[-1].strip():
        out.pop()
    return out


def parse_schema(path):
    """(frontmatter, preamble, sections): the shape every checker reads."""
    fm, _front, preamble, sections = parse_schema_full(path)
    return fm, preamble, sections


def lock_names(fm):
    """The schema's lock field names (state, who accepted, when), or []."""
    return [k.strip() for k in fm.get("lock_fields", "").split(",") if k.strip()]


def parse_schema_full(path):
    """parse_schema plus the `!frontmatter` pseudo-section (or None)."""
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except OSError as exc:
        die("cannot read schema %s: %s" % (path, exc))

    if not lines or lines[0].strip() != "---":
        die("%s: schema must begin with '---' frontmatter" % path)
    try:
        end = lines.index("---", 1)
    except ValueError:
        die("%s: unterminated frontmatter" % path)

    fm = {}
    for raw in lines[1:end]:
        s = raw.strip()
        if not s or s.startswith("#"):
            continue
        if ":" not in s:
            die("%s: frontmatter line is not 'key: value': %r" % (path, raw))
        k, v = s.split(":", 1)
        fm[k.strip()] = v.strip().strip('"').strip("'")

    def new_section(heading):
        return {"heading": heading, "phase": "before", "required": True,
                "guidance": {}, "body": []}

    preamble, front, sections, cur, sink = None, None, [], None, None
    for raw in lines[end + 1:]:
        if HEADING.match(raw):
            cur = new_section(raw.rstrip())
            sections.append(cur)
            sink = None
            continue
        s = raw.strip()
        if s.startswith("!"):
            parts = s[1:].split(None, 1)
            name = parts[0]
            arg = parts[1].strip() if len(parts) > 1 else ""
            if name == "preamble":
                # A pseudo-section with no heading, rendered under the H1. It
                # takes guidance and body like any other, so every artifact
                # kind gets the same treatment -- including an ad-hoc entry,
                # which is five labelled lines and no headings at all.
                if preamble is None:
                    preamble = new_section(None)
                cur = preamble
                sink = cur["body"]
            elif name == "frontmatter":
                # A pseudo-section rendered as a `---` YAML block before the
                # H1, for an artifact carrying fields a gate reads (a design
                # brief's lock). Body only: guidance would land inside the
                # YAML block.
                if front is None:
                    front = new_section(None)
                cur = front
                sink = cur["body"]
            elif name == "body":
                if cur is None:
                    die("%s: !body before any heading" % path)
                sink = cur["body"]
            elif name in LEVELS:
                if cur is None:
                    die("%s: !%s before any heading" % (path, name))
                if cur is front:
                    die("%s: !%s under !frontmatter; the block takes !body only"
                        % (path, name))
                cur["guidance"][name] = []
                sink = cur["guidance"][name]
            elif name == "phase":
                if arg not in ("before", "after"):
                    die("%s: !phase must be 'before' or 'after'" % path)
                cur["phase"] = arg
            elif name == "required":
                cur["required"] = arg == "true"
            else:
                die("%s: unknown directive !%s" % (path, name))
            continue
        if sink is not None:
            sink.append(raw)

    # A schema with neither is empty and generates nothing. One or the other
    # is enough: an ad-hoc entry is a labelled field block with no headings of
    # its own, because it lives inside a shared list rather than its own file.
    if not sections and preamble is None:
        die("%s: schema declares neither sections nor a preamble" % path)
    for sec in sections:
        if not sec["guidance"].get("standard"):
            die("%s: section %r has no !standard guidance; every other level "
                "falls back to it" % (path, sec["heading"]))
    if "lock_fields" in fm and len(lock_names(fm)) != 3:
        die("%s: lock_fields names three fields: state, who accepted, when"
            % path)
    return fm, front, preamble, sections


ADR_FILE = re.compile(r"^(?:ADR-)?(\d{4})-")


def next_adr_id(directory):
    """`ADR-NNNN`, the number after the highest in `directory`, counting both
    file-name shapes (`NNNN-title.md` before ADR-0066, `ADR-NNNN-title.md`
    after). A template (number 0000) never raises it. No directory: ADR-0001."""
    top = 0
    try:
        names = os.listdir(directory)
    except OSError:
        names = []
    for name in names:
        m = ADR_FILE.match(name)
        if m:
            top = max(top, int(m.group(1)))
    return "ADR-%04d" % (top + 1)


def substitutions(fm, template_mode):
    """Build {placeholder: value}. Unset keys stay verbatim so a missing
    answer reads as missing rather than as an empty string someone chose."""
    subs = {}
    for item in os.environ.get("SUBS", "").split("\n"):
        if "=" in item:
            k, v = item.split("=", 1)
            subs[k.strip()] = v
    if fm.get("kind") == "adr" and not template_mode and "id" not in subs:
        subs["id"] = next_adr_id(os.environ.get("DECISIONS_DIR") or ".ai/decisions")
    if template_mode:
        for key, val in fm.items():
            if key.endswith("_placeholder"):
                subs.setdefault(key[: -len("_placeholder")], val)
    return subs


def apply_subs(text, subs):
    return PLACEHOLDER.sub(lambda m: subs.get(m.group(1), m.group(0)), text)


def guidance_for(section, level):
    g = section["guidance"]
    return trim(g.get(level) or g.get("standard") or [])


def as_comment(lines):
    """Render guidance as an HTML comment. Guidance lives ONLY here; !body is
    emitted bare. That is the invariant making every guidance level produce a
    byte-identical file once comments are stripped."""
    lines = trim(lines)
    if not lines:
        return []
    if len(lines) == 1:
        return ["<!-- FILL: %s -->" % lines[0].strip()]
    out = ["<!-- FILL: " + lines[0].strip()]
    for line in lines[1:]:
        out.append(("     " + line.rstrip()) if line.strip() else "")
    out[-1] += " -->"
    return out


def render(schema_path, level, template_mode):
    fm, front, preamble, sections = parse_schema_full(schema_path)
    subs = substitutions(fm, template_mode)
    sub = lambda t: apply_subs(t, subs)

    out = []
    if front is not None and trim(front["body"]):
        out += ["---"] + [sub(l) for l in trim(front["body"])] + ["---", ""]
    # title_prefix is "# " for an artifact that owns its file, and "### " for
    # an entry generated into a shared list such as 35.AD_HOC_TASKS.md.
    out += [sub(fm.get("title_prefix", "# ") + fm.get("title_pattern", "{id}")), ""]
    for sec in ([preamble] if preamble else []) + sections:
        if sec["heading"]:
            out += [sec["heading"], ""]
        comment = as_comment(guidance_for(sec, level))
        if comment:
            out += comment + [""]
        body = trim(sec["body"])
        if body:
            out += [sub(l) for l in body] + [""]
    return "\n".join(trim(out))


def frontmatter_end(lines):
    """1-based line of the `---` closing a leading frontmatter block, else 0.
    Its lines are fields and YAML comments, never headings."""
    if lines and lines[0].lstrip("﻿").strip() == "---":
        for n in range(1, len(lines)):
            if lines[n].strip() == "---":
                return n + 1
    return 0


def read_frontmatter(lines):
    """({key: value}, [problems]) of an artifact's leading block, or (None, [])
    when it has none. Scalars only; a ` #` starts a comment."""
    end = frontmatter_end(lines)
    if not end:
        return None, []
    meta, bad = {}, []
    for raw in lines[1:end - 1]:
        s = raw.strip()
        if not s or s.startswith("#"):
            continue
        if ":" not in s:
            bad.append("frontmatter line is not 'key: value': %r" % s[:50])
            continue
        k, v = s.split(":", 1)
        v = re.sub(r"(^|\s)#.*$", "", v).strip().strip('"').strip("'")
        meta[k.strip()] = v
    return meta, bad


def lock_problems(meta, names):
    """What is wrong with a lockable artifact's three fields (state, who, when).
    The commit is the lock, but an accepted brief with nobody's name on it, or
    a draft carrying one, is a record that cannot be trusted."""
    state, who, when = names
    missing = ["frontmatter lacks the lock field '%s'" % k
               for k in names if k not in meta]
    if missing:
        return missing
    out = []
    if meta[state] not in LOCK_STATES:
        out.append("%s must be empty or 'accepted', not '%s'"
                   % (state, meta[state]))
    elif meta[state] == "accepted":
        if not meta[who]:
            out.append("%s is accepted but %s is empty" % (state, who))
        try:
            if not ISO_DATE.match(meta[when]):
                raise ValueError
            datetime.date.fromisoformat(meta[when])
        except ValueError:
            out.append("%s is accepted but %s is not a YYYY-MM-DD date: '%s'"
                       % (state, when, meta[when]))
    elif meta[who] or meta[when]:
        out.append("%s is empty but %s or %s is filled; they are written on "
                   "acceptance only" % (state, who, when))
    return out


def headings_of(path):
    """Headings in a finished artifact, skipping fenced code blocks -- task
    files routinely contain ``` blocks whose lines start with # -- and a
    leading frontmatter block."""
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except OSError as exc:
        die("cannot read artifact %s: %s" % (path, exc))
    found, fenced, skip = [], False, frontmatter_end(lines)
    for n, line in enumerate(lines, 1):
        if n <= skip:
            continue
        if FENCE.match(line):
            fenced = not fenced
            continue
        if not fenced and HEADING.match(line):
            found.append((n, line.rstrip()))
    return lines, found


def depth(heading):
    return len(heading) - len(heading.lstrip("#"))


def section_bodies(lines, found):
    """Text under each heading. A heading immediately followed by a DEEPER one
    is a parent -- `## Execution log` over `### Attempt 1` -- and its content
    is its children's, so it is reported as its children's rather than empty."""
    bodies, bounds = {}, [n for n, _ in found] + [len(lines) + 1]
    for i, (n, head) in enumerate(found):
        body = lines[n:bounds[i + 1] - 1]
        if i + 1 < len(found) and depth(found[i + 1][1]) > depth(head):
            body = lines[n:bounds[-1] - 1]
        bodies[head] = body
    return bodies


def check(artifact_path, schema_path):
    fm, _, sections = parse_schema(schema_path)
    lines, found = headings_of(artifact_path)
    present = [h for _, h in found]
    bodies = section_bodies(lines, found)
    schema_order = [s["heading"] for s in sections]
    superseded = [s.strip() for s in fm.get("superseded", "").split(",") if s.strip()]
    allow_extra = fm.get("allow_extra", "true") == "true"
    problems = []

    # A schema with lock_fields owns a lockable artifact (a design brief): its
    # frontmatter is required and its lock fields checked, and "complete"
    # means accepted rather than a status line reading done.
    lock, accepted = lock_names(fm), False
    if lock:
        meta, bad = read_frontmatter(lines)
        if meta is None:
            problems.append("frontmatter required: the artifact must begin with "
                            "a '---' block holding %s" % ", ".join(lock))
        else:
            problems += bad + lock_problems(meta, lock)
            accepted = meta.get(lock[0], "") == "accepted"

    for sec in sections:
        if sec["required"] and sec["heading"] not in present:
            problems.append("missing required section: %s" % sec["heading"])

    for head in present:
        bare = head.lstrip("#").strip()
        if bare in superseded:
            problems.append(
                "superseded section: %s -- replaced by the current schema; "
                "see %s" % (head, os.path.basename(schema_path)))
        elif head not in schema_order and not allow_extra:
            problems.append("section not in schema: %s" % head)

    known = [h for h in present if h in schema_order]
    expected = [h for h in schema_order if h in known]
    if known != expected:
        problems.append(
            "sections out of schema order.\n      found:    %s\n      expected: %s"
            % (" > ".join(known), " > ".join(expected)))

    for n, line in enumerate(lines, 1):
        if LEFTOVER.search(SHOWN.sub("", line)):
            problems.append(
                "line %d: unfilled generator marker still present: %s"
                % (n, line.strip()[:70]))
            break

    budget = fm.get("max_lines", "")
    if budget:
        used = len(trim(lines))
        if used > int(budget):
            problems.append("over budget: %d lines > max_lines %s (ADR-0033)"
                            % (used, budget))

    blob = "\n".join(lines).lower()
    if lock:
        complete = accepted
    else:
        complete = re.search(r"status.{0,40}\b(completed|done)\b", blob)
    if complete:
        for sec in sections:
            if sec["phase"] != "after" or not sec["required"]:
                continue
            body = trim(bodies.get(sec["heading"], []))
            if not body:
                problems.append(
                    "%s is empty but the artifact is marked complete -- it is "
                    "written after the work, so an empty one means the claim "
                    "is unverified" % sec["heading"])
    return problems


def close_notes(artifact_path, schema_path):
    """Advisories for a complete artifact missing a schema's `close_fields`.

    A field written at close only where a tool supplies it (a task's Cost and
    Agents lines, ADR-0070 and ADR-0078) is not required: a session without
    the tool closes the task legitimately, and its cost stays unknown. So its
    absence is a note that `check` prints beside OK, never a failure, and the
    many-artifact modes the gate runs say nothing about it.
    """
    fm, _, _ = parse_schema(schema_path)
    fields = [f.strip() for f in fm.get("close_fields", "").split(",") if f.strip()]
    if not fields or lock_names(fm):
        return []
    lines, _ = headings_of(artifact_path)
    if not re.search(r"status.{0,40}\b(completed|done)\b", "\n".join(lines).lower()):
        return []
    missing = []
    for field in fields:
        form = re.compile(r"^(\*\*%s\*\*:|- %s:)" % (re.escape(field), re.escape(field)))
        if not any(form.match(line) for line in lines):
            missing.append("no %s recorded" % field.lower())
    if not missing:
        return []
    hint = fm.get("close_hint", "")
    return ["%s%s" % (", ".join(missing), " -- %s" % hint if hint else "")]


def with_banner(banner, rendered):
    """The generated-file banner on top, or after the closing `---` when the
    output opens with frontmatter: a block that is not on line 1 is not
    frontmatter to a reader."""
    lines = rendered.split("\n")
    end = frontmatter_end(lines)
    if not end:
        return banner + "\n\n" + rendered
    return "\n".join(lines[:end]) + "\n\n" + banner + "\n\n" \
        + "\n".join(lines[end:]).lstrip("\n")


def sync():
    """Render every schema:dest pair in one interpreter.

    Batched deliberately. One subprocess pair per template cost tests/
    validate.sh 1.4s of its 2.1s baseline on a /mnt/c checkout, measured
    rather than assumed; doing it in-process gave that back. The repo's rule
    is not to delete checks to buy back time the filesystem is spending --
    this was process spawn, which is ours to spend or not.
    """
    out_root = os.environ.get("OUT", ".")
    banner = os.environ["BANNER"]
    # CHECK compares in memory instead of writing. No scratch tree, so no
    # mktemp/find/cmp/rm round trip -- which on a /mnt/c checkout is most of
    # what this pass costs. It also removes the failure mode where a stale
    # scratch directory makes the comparison pass vacuously.
    check_only = os.environ.get("CHECK") == "1"
    count, stale = 0, []
    for pair in os.environ["TARGETS"].split("\n"):
        pair = pair.strip()
        if not pair or ":" not in pair:
            continue
        schema, dest = pair.split(":", 1)
        text = with_banner(banner.replace("{schema}", schema),
                           render(schema, "standard", True)) + "\n"
        dest_path = os.path.join(out_root, dest)
        if check_only:
            try:
                with open(dest_path, encoding="utf-8") as fh:
                    current = fh.read()
            except OSError:
                stale.append((dest, "missing"))
                continue
            if current != text:
                stale.append((dest, "stale against %s" % schema))
            continue
        os.makedirs(os.path.dirname(dest_path) or ".", exist_ok=True)
        with open(dest_path, "w", encoding="utf-8") as fh:
            fh.write(text)
        count += 1
    if check_only:
        for dest, why in stale:
            sys.stderr.write(
                "TEMPLATES: %s is %s — run scripts/sync-templates.sh and "
                "commit the result\n" % (dest, why))
        if stale:
            raise SystemExit(1)
        return
    sys.stderr.write("sync-templates.sh: wrote %d templates under %s\n"
                     % (count, out_root))


def check_many():
    """Check many artifacts against one schema, parsing the schema once."""
    schema = os.environ["SCHEMA"]
    parse_schema(schema)          # fail fast on a malformed schema
    bad = 0
    for path in os.environ["ARTIFACTS"].split("\n"):
        path = path.strip()
        if not path:
            continue
        problems = check(path, schema)
        if problems:
            bad += 1
            sys.stderr.write("FAIL %s\n" % path)
            for p in problems:
                sys.stderr.write("    - %s\n" % p)
    if bad:
        raise SystemExit(1)


def check_groups():
    """Check many artifacts of SEVERAL kinds in one interpreter.

    ARTIFACT_GROUPS is one 'schema<TAB>artifact' pair per line. Named that
    and not GROUPS: bash has a built-in GROUPS array, so the assignment is
    silently dropped rather than exported -- observed, as a KeyError. Each schema is parsed
    once however many artifacts cite it, and the whole gate pass costs one
    process instead of one per kind.
    """
    groups = {}
    for line in os.environ["ARTIFACT_GROUPS"].split("\n"):
        if "\t" not in line:
            continue
        schema, path = line.split("\t", 1)
        schema, path = schema.strip(), path.strip()
        if schema and path:
            groups.setdefault(schema, []).append(path)
    bad = 0
    for schema in sorted(groups):
        parse_schema(schema)      # fail fast, and prime the parse
        for path in groups[schema]:
            problems = check(path, schema)
            if problems:
                bad += 1
                sys.stderr.write("FAIL %s\n" % path)
                for pr in problems:
                    sys.stderr.write("    - %s\n" % pr)
    if bad:
        sys.stderr.write("ARTIFACTS: %d artifact(s) do not match their schema\n" % bad)
        raise SystemExit(1)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    schema = os.environ.get("SCHEMA", "")
    if mode == "sync":
        sync()
    elif mode == "check-many":
        check_many()
    elif mode == "check-groups":
        check_groups()
    elif mode == "render":
        if os.environ.get("FILENAME_ONLY") == "1":
            fm, _, _ = parse_schema(schema)
            subs = substitutions(fm, os.environ.get("TEMPLATE") == "1")
            name = apply_subs(fm.get("filename_pattern", "{id}.md"), subs)
            # The pattern is relative to .ai/, except for a schema saying
            # `filename_root: repo` (a design brief: docs/design/...). With
            # ROOT set the full path under that repository root is printed.
            root = os.environ.get("ROOT", "")
            if root:
                base = root if fm.get("filename_root") == "repo" \
                    else os.path.join(root, ".ai")
                name = os.path.join(base, name).replace(os.sep, "/")
            print(name)
            return
        print(render(schema, os.environ.get("GUIDANCE", "standard"),
                     os.environ.get("TEMPLATE") == "1"))
    elif mode == "check":
        problems = check(os.environ["ARTIFACT"], schema)
        notes = close_notes(os.environ["ARTIFACT"], schema)
        if problems:
            sys.stderr.write("FAIL %s\n" % os.environ["ARTIFACT"])
            for p in problems:
                sys.stderr.write("    - %s\n" % p)
            for n in notes:
                sys.stderr.write("    note: %s\n" % n)
            raise SystemExit(1)
        print("OK   %s" % os.environ["ARTIFACT"])
        for n in notes:
            print("     note: %s" % n)
    else:
        die("mode must be 'render' or 'check'")


if __name__ == "__main__":
    main()

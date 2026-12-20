#!/usr/bin/env python3
"""Record a session's cost on a task brief, summed over sessions (ADR-0078).

Usage:
  brief_cost.py record <brief> [--session ID] < lines

stdin holds agent-watch's `cost` tool answer (or `/agent-watch cost`'s, pasted):
a `**Cost**:` line, an `**Agents**:` line, and a `Session: <id>` line that
--session overrides. The brief keeps one record per session, an HTML comment
under the two lines:

  <!-- cost session <id>: <Cost text> | <Agents text> -->

and its `**Cost**:` and `**Agents**:` lines are rewritten as the sum of every
record. Recording a session again replaces its record, so running this twice
counts the session once. A Cost line already on the brief with no record (one
pasted by hand) is kept as the record `earlier`. The lines go where the Cost
line was, else after `**Summary**:`, else after the `- Status:` bullet of a
`## Status` section (as `- Cost:` and `- Agents:`).

Exit 0 written, 1 refused (an unreadable line, on stdin or on the brief; the
brief is untouched), 2 usage. Where agent-watch is not loaded there is nothing
to record: do not run this, and never write a $0 line for an unknown cost.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "dashboard"))
import pm_briefs as B  # noqa: E402

RECORD = re.compile(r"^<!-- cost session (\S+): (.*?)(?: \| (.*?))? -->$")
EARLIER = "earlier"


def die(code, msg):
    sys.stderr.write("brief_cost.py: %s\n" % msg)
    raise SystemExit(code)


# agent-watch writes an amount under half a cent `<$0.01`, a form the readers
# never took (ADR-0078): it is the cent rounding every amount gets, written
# `$0.00`, so a session that ran a few Haiku tokens is still recorded.
UNDER_A_CENT = re.compile(r"<\$0\.01\b")


def read_input(text):
    """(cost text, agents text or None, session or None) from the tool's answer."""
    cost = agents = session = None
    for line in text.splitlines():
        s = UNDER_A_CENT.sub("$0.00", line.strip())
        if s.startswith("**Cost**:"):
            cost = s[len("**Cost**:"):].strip()
        elif s.startswith("**Agents**:"):
            agents = s[len("**Agents**:"):].strip()
        elif s.lower().startswith("session:"):
            session = s.split(":", 1)[1].strip() or None
    return cost, agents, session


def checked(cost, agents, where):
    """Parse both texts or refuse, naming where they came from."""
    c, why = B.parse_cost(cost)
    if c is None:
        die(1, "%s: the Cost line does not read: %s" % (where, why))
    a = None
    if agents is not None:
        a, why = B.parse_agents(agents)
        if a is None:
            die(1, "%s: the Agents line does not read: %s" % (where, why))
    return c, a


def less_cost(now, before):
    """This session's Cost less what it already put on other briefs, or why not.

    A session's figures only grow, so each part is the difference, a model's
    `+` kept from the later figure. A part that would fall below zero by more
    than rounding means the two do not come from one session, and is refused.
    """
    models = {m["model"]: dict(m) for m in now["models"]}
    for m in before["models"]:
        one = models.get(m["model"])
        if one is None or one["usd"] < m["usd"] - 0.01:
            return None, "%s's figure is smaller than the session already recorded" % m["model"]
        one["usd"] = max(0.0, round(one["usd"] - m["usd"], 2))
    left = [m for m in models.values() if m["usd"] > 0 or m.get("lower_bound")]
    if now["usd"] < before["usd"] - 0.01 * (1 + len(now["models"])) or now["tokens"] < before["tokens"] * 0.9:
        return None, "the session's total is smaller than it already recorded"
    unpriced = max(0, (now.get("unpriced_tokens") or 0) - (before.get("unpriced_tokens") or 0))
    return {"usd": round(sum(m["usd"] for m in left), 2),
            "tokens": max(0, now["tokens"] - before["tokens"]), "models": left,
            "unpriced_tokens": unpriced, "lower_bound": any(m.get("lower_bound") for m in left) or bool(unpriced),
            "price_date": now["price_date"]}, None


def less_agents(now, before):
    """This session's Agents entries less those already on other briefs, or why not.

    Per type: runs, tokens, seconds, each outcome and each model's runs are
    the difference. A run that ended after an earlier record changes its
    outcome (`running` then `ok`), so an outcome or model count below zero is
    not a difference one can take: it is refused, never guessed.
    """
    by_type = {e["type"]: e for e in now}
    out = []
    for e in before:
        if e["type"] not in by_type:
            return None, "%s was recorded before but is not in this session's line" % e["type"]
    for e in now:
        b = next((x for x in before if x["type"] == e["type"]), None)
        if b is None:
            out.append(e)
            continue
        runs = e["runs"] - b["runs"]
        if runs < 0:
            return None, "%s has fewer runs than the session already recorded" % e["type"]
        if runs == 0:
            continue
        outcomes = {w: e["outcomes"].get(w, 0) - b["outcomes"].get(w, 0)
                    for w in set(e["outcomes"]) | set(b["outcomes"])}
        earlier_models = {m["model"]: m["runs"] for m in b["models"]}
        models = [{"model": m["model"], "runs": m["runs"] - earlier_models.pop(m["model"], 0)} for m in e["models"]]
        if earlier_models or any(n < 0 for n in outcomes.values()) or any(m["runs"] < 0 for m in models):
            return None, "%s's runs changed outcome or model since the earlier record" % e["type"]
        usd = None if e["usd"] is None else max(0.0, round(e["usd"] - (b["usd"] or 0.0), 2))
        out.append(dict(e, runs=runs, tokens=max(0, e["tokens"] - b["tokens"]),
                        outcomes={w: n for w, n in outcomes.items() if n},
                        models=[m for m in models if m["runs"]], usd=usd,
                        seconds=max(0, e["seconds"] - b["seconds"])))
    return out, None


def elsewhere(path, session):
    """This session's records on the other briefs beside `path`: (cost, agents, names)."""
    folder = os.path.dirname(os.path.abspath(path))
    costs, agents, names = [], [], []
    for name in sorted(os.listdir(folder)):
        other = os.path.join(folder, name)
        if not name.endswith(".md") or os.path.abspath(other) == os.path.abspath(path):
            continue
        try:
            with open(other, encoding="utf-8") as fh:
                text = fh.read()
        except OSError:
            continue
        for line in text.split("\n"):
            m = RECORD.match(line.strip())
            if m and m.group(1) == session:
                c, a = checked(m.group(2), m.group(3), other)
                costs.append(c)
                agents.append(a)
                names.append(name)
    return costs, agents, names


def scan(lines):
    """Where the brief keeps its fields: indexes of the Cost, Agents, Summary
    and `- Status:` lines (the forms `status_block_field` reads) and of every
    record, outside fenced code."""
    found = {"cost": None, "agents": None, "summary": None, "status": None,
             "style": "bold", "records": []}
    section, fence = None, None
    for i, line in enumerate(lines):
        stripped = line.strip()
        if fence:
            if stripped[:3] == fence:
                fence = None
            continue
        if stripped[:3] in ("```", "~~~"):
            fence = stripped[:3]
            continue
        if RECORD.match(stripped):
            found["records"].append(i)
            continue
        if line.startswith("## "):
            section = line[3:].strip().lower()
            continue
        if section not in (None, "status"):
            continue
        for key, label in (("cost", "Cost"), ("agents", "Agents"), ("summary", "Summary")):
            if line.startswith("**%s**:" % label) and found[key] is None:
                found[key] = i
            elif section == "status" and line.startswith("- %s:" % label) and found[key] is None:
                found[key] = i
                if key == "cost":
                    found["style"] = "bullet"
        if section == "status" and line.startswith("- Status:") and found["status"] is None:
            found["status"] = i
    return found


def field_text(line):
    return line.split(":", 1)[1].strip()


def record(path, stdin_text, session):
    cost_text, agents_text, said = read_input(stdin_text)
    session = session or said
    if not session:
        die(2, "no session id: pass --session, or give the tool's `Session:` line")
    if not re.match(r"^\S+$", session) or session == EARLIER:
        die(2, "the session id must be one word, not `%s`" % EARLIER)
    if cost_text is None:
        die(1, "stdin has no `**Cost**:` line; with no agent-watch there is no cost to record")
    if agents_text is None:
        die(1, "stdin has no `**Agents**:` line: agent-watch prints both")
    now_cost, now_agents = checked(cost_text, agents_text, "stdin")
    # One session may close several tasks (session-rules.md, rule 2), and its
    # figures cover all of them: what it already recorded on another brief is
    # taken off, so each session's spend lands on the briefs once.
    other_costs, other_agents, shared = elsewhere(path, session)
    agents_why = None
    if shared:
        share, why = less_cost(now_cost, B.sum_costs(other_costs))
        if share is None:
            die(1, "session %s on %s: %s" % (session, ", ".join(shared), why))
        try:
            cost_text = B.format_cost(share)
            rest, agents_why = (less_agents(now_agents, B.sum_agent_lines(other_agents))
                                if all(a is not None for a in other_agents)
                                else (None, "a record there has no Agents line"))
            agents_text = B.format_agents(rest) if rest is not None else None
        except ValueError as exc:
            die(1, str(exc))

    try:
        with open(path, encoding="utf-8") as fh:
            original = fh.read()
    except OSError as exc:
        die(2, "cannot read %s: %s" % (path, exc))
    lines = original.split("\n")
    found = scan(lines)

    records = {}
    for i in found["records"]:
        m = RECORD.match(lines[i].strip())
        checked(m.group(2), m.group(3), "%s line %d" % (path, i + 1))
        records[m.group(1)] = (m.group(2), m.group(3))
    if not records and found["cost"] is not None:
        old_agents = field_text(lines[found["agents"]]) if found["agents"] is not None else None
        checked(field_text(lines[found["cost"]]), old_agents, "%s line %d" % (path, found["cost"] + 1))
        records[EARLIER] = (field_text(lines[found["cost"]]), old_agents)
    replaced = session in records
    records[session] = (cost_text, agents_text)

    parsed = [checked(c, a, "record %s" % k) for k, (c, a) in records.items()]
    try:
        cost_sum = B.format_cost(B.sum_costs(c for c, _ in parsed))
        every_agents = all(a is not None for _, a in parsed)
        agents_sum = B.format_agents(B.sum_agent_lines(a for _, a in parsed)) if every_agents else None
    except ValueError as exc:
        die(1, str(exc))

    style = found["style"]
    if found["cost"] is not None:
        at = found["cost"]
    elif found["summary"] is not None:
        at = found["summary"] + 1
    elif found["status"] is not None:
        at, style = found["status"] + 1, "bullet"
    else:
        die(1, "%s has no `**Summary**:` line and no `- Status:` bullet to put the lines under" % path)
    form = "- %s: %s" if style == "bullet" else "**%s**: %s"
    block = [form % ("Cost", cost_sum)]
    if agents_sum is not None:
        block.append(form % ("Agents", agents_sum))
    block += ["<!-- cost session %s: %s%s -->" % (k, c, "" if a is None else " | %s" % a)
              for k, (c, a) in records.items()]

    drop = set(found["records"]) | {found[k] for k in ("cost", "agents") if found[k] is not None}
    out = []
    for i, line in enumerate(lines):
        if i == at:
            out.extend(block)
        if i not in drop:
            out.append(line)
    if at >= len(lines):
        out.extend(block)
    text = "\n".join(out)
    if text != original:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)

    print("%s session %s on %s (%d session%s)" % (
        "replaced" if replaced else "recorded", session, path,
        len(records), "" if len(records) == 1 else "s"))
    for line in block[:2]:
        print(line)
    if shared:
        print("note: this session's figures less what it recorded on %s: each "
              "session's spend lands on the briefs once" % ", ".join(sorted(set(shared))))
    if agents_why:
        print("note: this session's agents could not be split from the other briefs' (%s)" % agents_why)
    dates = sorted({c["price_date"] for c, _ in parsed})
    if len(dates) > 1:
        print("note: the sessions were priced at different tables (%s); each figure keeps "
              "its own, and the line names the newest" % ", ".join(dates))
    if agents_sum is None:
        print("note: a record has no Agents line, so the brief carries none: "
              "a sum over some sessions would read as all of them")


def main(argv):
    if len(argv) < 2 or argv[0] != "record":
        sys.stderr.write(__doc__.split("\n\n")[1] + "\n")
        raise SystemExit(2)
    path, session, rest = argv[1], None, argv[2:]
    while rest:
        if rest[0] == "--session" and len(rest) > 1:
            session, rest = rest[1], rest[2:]
        else:
            die(2, "unknown argument: %s" % rest[0])
    record(path, sys.stdin.read(), session)


if __name__ == "__main__":
    main(sys.argv[1:])

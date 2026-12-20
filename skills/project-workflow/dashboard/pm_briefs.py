#!/usr/bin/env python3
"""
pm_briefs.py — one status classifier, two vocabularies
(S028.T001_SecondCorpusShape).

## Why this module exists

Two project layouts are in the wild, and both are correct for the project that
has them:

- **sprint-brief** (`project-workflow`): `S###_Sprint.T###_Name.md`, with a
  bolded `**Status**:` line in the preamble. This vault.
- **numbered-task** (`project-migration`): `TASK-####-slug.md`, with a
  `- Status:` line inside a `## Status` section. `ai-toolbox`.

They spell status differently — `completed` vs `done`, and the second adds
`planned`, `ready`, `review` and `cancelled`, which the first has never used.
A dashboard that serves both needs to read both.

## The one thing this module refuses to do

It does not merge the two vocabularies into one permissive set. `task_queue.py`
gates unattended runs on its own vocabulary, and the reason is argued at length
in its docstring: a status it cannot read must be reported, never guessed at,
because guessing in either direction either redoes finished work or skips real
work. Teaching it to also accept `planned` would silently reclassify any brief
that happens to use that word — a behaviour change to a gate, smuggled in as a
refactor for something else's benefit.

So the **algorithm** lives here once, and each caller supplies the vocabulary it
is entitled to. `task_queue.py` passes exactly the constants it always had, and
its behaviour is bit-for-bit what it was. [[.ai/workflow/decisions/0029-one-dashboard-shipped-by-the-skill|ADR-0029]]
decision 6 records why the dependency points this way: the dashboard is vendored
into projects that have no `task_queue.py`, so the shipped half cannot depend on
the un-shipped one.

Also the reader of a brief's estimated cost line (ADR-0070, `parse_cost`).

Stdlib only, Python-only per ADR-0003. Reads nothing; pure functions.
"""

from __future__ import annotations

import datetime as _dt
import re as _re

# Header fields live in the first handful of lines, one per line. A brief that
# grows a field should still be parsed, so this scans a window rather than
# hardcoding a line index.
HEADER_WINDOW = 14

# --- the sprint-brief vocabulary (project-workflow) -------------------------
# Exactly what task_queue.py has always used. Do not extend these to suit
# another layout; add a vocabulary instead.
SPRINT_PENDING_PREFIXES = ("not started", "in progress", "blocked")
SPRINT_DONE_PREFIXES = ("completed", "complete", "closed", "done")

# --- the numbered-task vocabulary (project-migration) -----------------------
# The template states seven values: planned|ready|in_progress|blocked|review|
# done|cancelled. The extras below are what the corpus actually contains
# alongside them.
TASK_PENDING_PREFIXES = (
    "planned", "ready", "not started", "not_started", "todo", "open", "backlog",
    "in_progress", "in progress", "wip", "doing", "review", "in review",
    "blocked", "waiting", "parked",
)
TASK_DONE_PREFIXES = ("done", "completed", "complete", "closed", "shipped")

# Cancelled is neither pending nor done: the work will not happen and did not
# happen. Counting it as done inflates completion; counting it as pending leaves
# a burn-down that never reaches zero. It is its own state, and it is excluded
# from scope entirely.
TASK_CANCELLED_PREFIXES = ("cancelled", "canceled", "superseded", "withdrawn")

# "No dependency at all", as actually written: `none`, `nothing.`,
# `nothing in \`S017\`. Deliberately independent of ...`. These must NOT become
# unresolved prose gates, or genuinely ready tasks never are.
NO_DEPENDENCY_PREFIXES = ("none", "nothing", "n/a", "-")


def classify_status(status_raw, pending_prefixes, done_prefixes,
                    cancelled_prefixes=(), strip_comment=False,
                    strip_markup=False):
    """Map a raw status to `pending` | `done` | `cancelled` | `unparseable`.

    Both sides are matched explicitly and neither is the default. Enumerating
    only the done-values would make an eighth spelling silently pending, and an
    already-closed task gets redone; enumerating only the pending-values would
    make a new pending word silently done, and real work is skipped. Neither
    default is safe, so this takes neither.

    Comparison is on the lowercased text, because corpora mix `complete` and
    `CLOSED` freely, and many statuses carry a trailing clause on the same line
    (`CLOSED (2026-09-19), closing S009_CitationsAndSchema`) — hence prefix
    matching rather than equality.

    `strip_comment` drops a trailing `#` comment before matching, and is
    **off by default on purpose**. The numbered-task template ships its status
    line as `- Status: done   # planned|ready|in_progress|blocked|review|done|
    cancelled`, so the real value is followed by every other value as
    documentation.

    Stated precisely, because it was measured rather than assumed: **this
    changes no answer today.** With the 16-prefix vocabulary below, the
    unfilled-template guard's `all()` never holds against that line, so the
    comment is harmless — by accident. Trim the pending vocabulary to the three
    values the template itself lists and the guard fires on every brief in the
    corpus, turning 116 done tasks into 116 unparseable ones. So this is a guard
    against a future vocabulary edit, not a fix for a live defect, and it is
    documented as such rather than credited with work it is not doing.

    The sprint-brief layout has never used `#` in a status, and turning this on
    for it would be a behaviour change to `task_queue.py`'s gate for another
    layout's benefit.

    `strip_markup` is off for the same reason and needed for the same corpus:
    that layout writes its value bolded, `- Status: **done**`, and 4 of its 121
    briefs were reported unparseable until this existed — including one reading
    `**cancelled — superseded by ADR-0017's rejection**`, which is about as
    clearly stated as a status gets. Prefix matching against raw markdown is the
    bug; stripping it in the sprint layout, where statuses are written plain and
    a `**blocked on ...**` clause follows the real value, would change which
    prefix wins.
    """
    if status_raw is None:
        return "unparseable"
    text = status_raw.strip().lower()
    if strip_comment:
        text = text.split("#", 1)[0].strip()
    if strip_markup:
        text = text.replace("**", "").replace("`", "").replace("*", "")
        text = text.replace("~~", "").strip()
    if not text:
        return "unparseable"

    # An unfilled template lists every value on one line as documentation
    # (`not started | in progress | blocked | completed`). Guard so a copied but
    # unfilled brief is reported rather than counted as whatever comes first.
    # Requires *every* pending value to be present, which is what makes it a
    # template test rather than a test for "a status with pipes in it".
    if text.count("|") >= 3 and all(p in text for p in pending_prefixes):
        return "unparseable"

    # Cancelled first: `cancelled` must not be reached by a `complete` test, and
    # `superseded` must not be read as pending.
    for prefix in cancelled_prefixes:
        if text.startswith(prefix):
            return "cancelled"
    for prefix in pending_prefixes:
        if text.startswith(prefix):
            return "pending"
    for prefix in done_prefixes:
        if text.startswith(prefix):
            return "done"
    return "unparseable"


# Which pending statuses mean what, for the board's own sub-state. Checked in
# order against the lowercased text: "blocked" is tested before "not started"
# because briefs are written `not started | **blocked on \`S017.T006\`**`, where
# the blocker is the informative half — reporting those as merely not-started
# would hide every real dependency stall on the board.
WORKFLOW_STATE_RULES = (
    ("blocked", "blocked"),
    ("waiting", "blocked"),
    ("parked", "blocked"),
    ("in progress", "in_progress"),
    ("in_progress", "in_progress"),
    ("wip", "in_progress"),
    ("doing", "in_progress"),
    # `review` is work that is done being written and not yet accepted. It is
    # in flight, not finished: counting it as done would close a task nobody has
    # accepted, which is the one direction that cannot be walked back.
    ("review", "in_progress"),
    ("not started", "not_started"),
    ("not_started", "not_started"),
    ("planned", "not_started"),
    ("ready", "not_started"),
    ("todo", "not_started"),
    ("backlog", "not_started"),
    ("open", "not_started"),
)


def workflow_state(state, status_raw):
    """The board sub-state for a task, given its coarse state and raw text."""
    if state in ("done", "cancelled", "unparseable"):
        return state
    text = (status_raw or "").lower()
    for needle, value in WORKFLOW_STATE_RULES:
        if needle in text:
            return value
    return "not_started"


def header_field(lines, label, window=HEADER_WINDOW):
    """Text after `**<label>**:` or `- <label>:` within the header window.

    Deliberately not a YAML parse: neither layout has frontmatter (checked
    live), so there is nothing to parse structurally and a prefix scan is the
    honest tool rather than a fallback. Both spellings are accepted because the
    two layouts differ only in that punctuation.
    """
    bold = "**%s**:" % label
    plain = "- %s:" % label
    bare = "%s:" % label
    for line in lines[:window]:
        stripped = line.strip()
        if line.startswith(bold):
            return line[len(bold):].strip()
        if stripped.lower().startswith(plain.lower()):
            return stripped[len(plain):].strip()
        if stripped.lower().startswith(bare.lower()):
            return stripped[len(bare):].strip()
    return None


# --- the estimated cost line (ADR-0070) -------------------------------------
# `**Cost**: $4.10 est. · 1.24M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 ·
# list prices 2026-11-03`, written at close from agent-watch's session totals,
# or the same after `- Cost:` in the bullet layout. All four parts or nothing:
# a line that cannot be read whole is reported, never half-read, because a
# guessed figure on a cost chart is worse than a gap the page admits to.
COST_SEPARATOR = _re.compile(r"\s+·\s+")
# A number as a printer writes one: thousands grouped by three or not at all,
# at most 15 digits, so `$4,10` is refused rather than read as $410 and a
# runaway digit string is refused rather than overflowing to inf.
_NUM = r"(?:\d{1,3}(?:,\d{3}){1,4}|\d{1,15})(?:\.\d{1,6})?"
_COST_TOTAL = _re.compile(r"^\$(" + _NUM + r")(\+?)\s+est\.$")
_COST_TOKENS = _re.compile(r"^(" + _NUM + r")\s*([kKMB]?)\s+tok$")
_COST_MODEL = _re.compile(r"^(\S+)\s+\$(" + _NUM + r")(\+?)$")
_COST_DATE = _re.compile(r"^list prices (\d{4}-\d{2}-\d{2})$")
_COST_UNPRICED = _re.compile(r"^(" + _NUM + r")\s*([kKMB]?)\s+tok unpriced$")
_TOKEN_SCALE = {"": 1, "k": 1000, "K": 1000, "M": 1000000, "B": 1000000000}


def _money(text):
    return round(float(text.replace(",", "")), 2)


def parse_cost(raw):
    """`(cost, None)` for a readable line, `(None, why)` otherwise.

    `cost` is `{"usd", "tokens", "models": [{"model", "usd"}], "unpriced_tokens",
    "lower_bound", "price_date"}`, models sorted largest first whatever order
    the line wrote. agent-watch's forms (S019.T023) are all accepted: an empty
    session (`$0.00 est. · 0 tok · list prices …`, no model), and a
    `<n> tok unpriced` part before the date, tokens of a model the price
    table lacks, which make `usd` a lower bound; and `$<usd>+` on a model
    (a turn priced only in part) and then on the total. A `+` total needs a
    `+` model or unpriced tokens to explain it, and a `+` model needs a `+`
    total: either alone contradicts the line and is refused. The per-model
    amounts must add up to the total within a cent per model, the rounding a
    printer that rounds each figure can introduce; more than that is two
    figures contradicting each other, and which one is right is a guess.
    """
    text = (raw or "").strip()
    if not text:
        return None, "the line is empty"
    parts = COST_SEPARATOR.split(text)
    if len(parts) < 3:
        return None, "expected `$<total> est. · <n> tok · <model> $<usd> … · list prices <date>`"
    total = _COST_TOTAL.match(parts[0])
    if not total:
        return None, "the first part is not `$<total> est.` or `$<total>+ est.`"
    tokens = _COST_TOKENS.match(parts[1])
    if not tokens:
        return None, "the second part is not `<n> tok`"
    date = _COST_DATE.match(parts[-1])
    if not date:
        return None, "the last part is not `list prices YYYY-MM-DD`"
    try:
        _dt.date.fromisoformat(date.group(1))
    except ValueError:
        return None, "the price date %s is not a date" % date.group(1)
    models, unpriced = [], None
    for part in parts[2:-1]:
        u = _COST_UNPRICED.match(part)
        if u:
            if unpriced is not None:
                return None, "`<n> tok unpriced` appears twice"
            unpriced = int(round(float(u.group(1).replace(",", "")) * _TOKEN_SCALE[u.group(2)]))
            continue
        m = _COST_MODEL.match(part)
        if not m:
            return None, "`%s` is not `<model> $<usd>`" % part
        models.append({"model": m.group(1), "usd": _money(m.group(2)),
                       "lower_bound": bool(m.group(3))})
    usd = _money(total.group(1))
    total_plus = bool(total.group(2))
    model_plus = any(m["lower_bound"] for m in models)
    if total_plus and not (model_plus or unpriced):
        return None, "the total is marked `+` but no model is `+` and no tokens are unpriced"
    if model_plus and not total_plus:
        return None, "a model is marked `+` but the total is not"
    if abs(sum(m["usd"] for m in models) - usd) > 0.01 * len(models) + 1e-9:
        return None, "the models add up to $%.2f, not the total $%.2f" % (
            sum(m["usd"] for m in models), usd)
    models.sort(key=lambda m: (-m["usd"], m["model"]))
    count = float(tokens.group(1).replace(",", "")) * _TOKEN_SCALE[tokens.group(2)]
    return {
        "usd": usd,
        "tokens": int(round(count)),
        "models": models,
        "unpriced_tokens": unpriced or 0,
        "lower_bound": total_plus or bool(unpriced),
        "price_date": date.group(1),
    }, None


def status_block_field(text, label):
    """The raw text of a brief's `label` field, else None (review M1).

    Read only where a brief keeps its fields: a `**Label**:` line at the
    start of a line in the header (above the first `## ` heading) or in the
    `## Status` section, or an unindented `- Label:` bullet of `## Status`.
    Never an indented bullet, a line in another section or anything inside
    a fenced code block: prose such as `  - Cost: the test takes 3.7 s` is
    not the field, and reporting it as an unreadable one would be a lie.
    """
    bold, bullet = "**%s**:" % label, "- %s:" % label
    section, fence = None, None
    for line in (text or "").splitlines():
        stripped = line.strip()
        marker = stripped[:3]
        if fence:
            if marker == fence:
                fence = None
            continue
        if marker in ("```", "~~~"):
            fence = marker
            continue
        if line.startswith("## "):
            section = line[3:].strip().lower()
            continue
        if section not in (None, "status"):
            continue
        if line.startswith(bold):
            return line[len(bold):].strip()
        if section == "status" and line.startswith(bullet):
            return line[len(bullet):].strip()
    return None


def cost_field(text):
    """The raw text of the brief's Cost field (see `status_block_field`)."""
    return status_block_field(text, "Cost")


# --- the agent usage line (ADR-0070) ------------------------------------------
# `**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.23M tok · $2.40 ·
# sonnet-5-5 · 3m46s; investigator 1 run · 1 ok · 243k tok · $0.49 ·
# sonnet-5-5 · 2m10s`, written at close from agent-watch beside the Cost line,
# or after `- Agents:`. One entry per agent type (task-orchestrator's roles,
# or a plain subagent type such as `Explore`). The same rule as the Cost
# line: every entry whole, or the line is reported and nothing is taken.
_AGENT_SEPARATOR = _re.compile(r"\s*;\s+")
_AGENT_RUNS = _re.compile(r"^(\S+)\s+(\d+)\s+runs?$")
_AGENT_OUTCOME = _re.compile(r"(\d+)\s+([A-Za-z][\w-]*)")
_AGENT_OUTCOMES = _re.compile(r"^\d+\s+[A-Za-z][\w-]*(?:\s+\d+\s+[A-Za-z][\w-]*)*$")
_AGENT_USD = _re.compile(r"^\$(?:(—|-)|(" + _NUM + r")(\+?))$")
_AGENT_REQ = _re.compile(r"^(.*?)\s+\(req\s+(\S+)\)$")
_AGENT_MIX_PART = _re.compile(r"^(\S+)\s+×(\d+)$")
_AGENT_DURATION = _re.compile(r"^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$")


def _agent_entry(text):
    """One `<type> <n> runs · … · <duration>` entry, or `(None, why)`."""
    parts = COST_SEPARATOR.split(text.strip())
    if len(parts) != 6:
        return None, "`%s` does not have six ` · ` fields" % text.strip()
    runs_m = _AGENT_RUNS.match(parts[0])
    if not runs_m:
        return None, "`%s` is not `<type> <n> runs`" % parts[0]
    kind, runs = runs_m.group(1), int(runs_m.group(2))
    if not _AGENT_OUTCOMES.match(parts[1]):
        return None, "`%s` is not `<n> <outcome> …`" % parts[1]
    outcomes = {}
    for count, word in _AGENT_OUTCOME.findall(parts[1]):
        outcomes[word] = outcomes.get(word, 0) + int(count)
    if sum(outcomes.values()) != runs:
        return None, "%s's outcomes count %d runs, not %d" % (
            kind, sum(outcomes.values()), runs)
    tokens = _COST_TOKENS.match(parts[2])
    if not tokens:
        return None, "`%s` is not `<n> tok`" % parts[2]
    usd = _AGENT_USD.match(parts[3])
    if not usd:
        return None, "`%s` is not `$<usd>`, `$<usd>+` or `$—`" % parts[3]
    mix, requested = parts[4], None
    req = _AGENT_REQ.match(mix)
    if req:
        mix, requested = req.group(1), req.group(2)
    if "," in mix or "×" in mix:
        models = []
        for piece in [p.strip() for p in mix.split(",")]:
            m = _AGENT_MIX_PART.match(piece)
            if not m:
                return None, "`%s` is not `<model> ×<n>`" % piece
            models.append({"model": m.group(1), "runs": int(m.group(2))})
        if sum(m["runs"] for m in models) != runs:
            return None, "%s's model mix counts %d runs, not %d" % (
                kind, sum(m["runs"] for m in models), runs)
    elif _re.match(r"^\S+$", mix):
        models = [{"model": mix, "runs": runs}]
    else:
        return None, "`%s` is not a model or a model mix" % parts[4]
    duration = _AGENT_DURATION.match(parts[5])
    if not parts[5] or not duration:
        return None, "`%s` is not a duration like `3m46s`" % parts[5]
    hours, minutes, seconds = (int(g or 0) for g in duration.groups())
    count = float(tokens.group(1).replace(",", "")) * _TOKEN_SCALE[tokens.group(2)]
    return {
        "type": kind,
        "runs": runs,
        "outcomes": outcomes,
        "tokens": int(round(count)),
        "usd": None if usd.group(1) else _money(usd.group(2)),
        # `$1.10+`: some of this type's runs had no list price (agent-watch).
        "usd_lower_bound": bool(usd.group(3)),
        "models": sorted(models, key=lambda m: (-m["runs"], m["model"])),
        "requested": requested,
        "seconds": hours * 3600 + minutes * 60 + seconds,
    }, None


def parse_agents(raw):
    """`(entries, None)` for a readable line, `(None, why)` otherwise.

    Each entry: `{"type", "runs", "outcomes": {word: n}, "tokens", "usd"
    (None for `$—`, unpriced), "models": [{"model", "runs"}], "requested",
    "seconds"}`. Outcomes and a model mix must count the entry's runs, and a
    type may appear once; a contradiction is refused, not resolved.
    """
    text = (raw or "").strip()
    if not text:
        return None, "the line is empty"
    if text.lower() == "none":
        # agent-watch's record of a session that ran no agent: no entries,
        # which is a fact, unlike a brief with no line at all.
        return [], None
    entries, seen = [], set()
    for piece in _AGENT_SEPARATOR.split(text):
        entry, why = _agent_entry(piece)
        if entry is None:
            return None, why
        if entry["type"] in seen:
            return None, "%s appears twice" % entry["type"]
        seen.add(entry["type"])
        entries.append(entry)
    return entries, None


def agents_field(text):
    """The raw text of the brief's Agents field (see `status_block_field`)."""
    return status_block_field(text, "Agents")


def sum_agents(entry_lists):
    """Sum per-type entries over many tasks, ordered by runs, then name.

    `usd` sums priced entries only and is None when none was priced;
    `unpriced_runs` counts the runs left out of it, and `usd_lower_bound` is
    true when either those or a `$<usd>+` entry make the sum a floor. `avg_seconds` is the
    total time over the runs.
    """
    by_type = {}
    for entries in entry_lists:
        for e in entries or ():
            t = by_type.setdefault(e["type"], {
                "type": e["type"], "runs": 0, "outcomes": {}, "tokens": 0,
                "usd": None, "unpriced_runs": 0, "usd_lower_bound": False,
                "models": {}, "requested": {},
                "seconds": 0, "tasks": 0,
            })
            t["runs"] += e["runs"]
            t["tasks"] += 1
            for word, n in e["outcomes"].items():
                t["outcomes"][word] = t["outcomes"].get(word, 0) + n
            t["tokens"] += e["tokens"]
            if e["usd"] is None:
                t["unpriced_runs"] += e["runs"]
                t["usd_lower_bound"] = True
            else:
                t["usd_lower_bound"] = t["usd_lower_bound"] or e.get("usd_lower_bound", False)
                t["usd"] = round((t["usd"] or 0.0) + e["usd"], 2)
            for m in e["models"]:
                t["models"][m["model"]] = t["models"].get(m["model"], 0) + m["runs"]
            if e.get("requested"):
                t["requested"][e["requested"]] = t["requested"].get(e["requested"], 0) + e["runs"]
            t["seconds"] += e["seconds"]
    out = []
    for t in by_type.values():
        t["models"] = [{"model": k, "runs": v} for k, v in
                       sorted(t["models"].items(), key=lambda kv: (-kv[1], kv[0]))]
        t["requested"] = [{"model": k, "runs": v} for k, v in
                          sorted(t["requested"].items(), key=lambda kv: (-kv[1], kv[0]))]
        t["avg_seconds"] = round(t["seconds"] / t["runs"], 1) if t["runs"] else None
        out.append(t)
    out.sort(key=lambda t: (-t["runs"], t["type"].lower()))
    return out


# --- writing the two lines, and summing sessions (ADR-0078) -----------------
# The writers mirror agent-watch's printers (`hooks/stats.ts`): the same
# token text, the same order, the same `+` and `$—`. Dollars are always
# written with two decimals (`$123.40`, never agent-watch's `$123`), a form
# `parse_cost` has always read, so a sum keeps its cents. Each writer's output
# is read back by its parser before it is returned: a line this module cannot
# read is never written.
_OUTCOME_ORDER = ("ok", "partial", "failed", "stopped", "running")


def tokens_text(n):
    """agent-watch's `tokensText`: `950`, `1.2k`, `1.2M` (one decimal, `.0` dropped)."""
    n = int(n)
    if n < 1000:
        return str(n)
    value, suffix = (n / 1000.0, "k") if n < 1000000 else (n / 1000000.0, "M")
    # Half up, as JavaScript's toFixed(1) rounds 1.25 to 1.3; Python's `%.1f` would give 1.2.
    text = "%.1f" % (int(value * 10 + 0.5) / 10.0)
    return (text[:-2] if text.endswith(".0") else text) + suffix


def _usd_text(usd):
    return "$%.2f" % usd


def duration_text(seconds):
    """agent-watch's `durationText`: `45s`, `3m46s`, `1h02m`."""
    s = int(round(seconds))
    if s < 60:
        return "%ds" % s
    if s < 3600:
        return "%dm%02ds" % (s // 60, s % 60)
    return "%dh%02dm" % (s // 3600, (s % 3600) // 60)


def format_cost(cost):
    """The Cost line's text (after `**Cost**: `) for a `parse_cost` dict.

    The total ends in `+` when a model does, as agent-watch writes it;
    unpriced tokens are their own part and leave the total unmarked.
    """
    models = sorted(cost["models"], key=lambda m: (-m["usd"], m["model"]))
    plus = any(m.get("lower_bound") for m in models)
    parts = ["%s%s est." % (_usd_text(cost["usd"]), "+" if plus else ""),
             "%s tok" % tokens_text(cost["tokens"])]
    parts += ["%s %s%s" % (m["model"], _usd_text(m["usd"]), "+" if m.get("lower_bound") else "")
              for m in models]
    if cost.get("unpriced_tokens"):
        parts.append("%s tok unpriced" % tokens_text(cost["unpriced_tokens"]))
    parts.append("list prices %s" % cost["price_date"])
    text = " · ".join(parts)
    back, why = parse_cost(text)
    if back is None:
        raise ValueError("the summed Cost line would not read back: %s (%s)" % (why, text))
    return text


def sum_costs(costs):
    """Several sessions' parsed Cost lines as one, in `parse_cost`'s shape.

    Totals, tokens and unpriced tokens add; models merge by name, a `+` on
    any session's model keeping it on the sum; the price date is the newest.
    Each session's figure stays priced at its own table: nothing is repriced.
    """
    costs = list(costs)
    if not costs:
        raise ValueError("no Cost line to sum")
    models = {}
    for cost in costs:
        for m in cost["models"]:
            one = models.setdefault(m["model"], {"model": m["model"], "usd": 0.0, "lower_bound": False})
            one["usd"] = round(one["usd"] + m["usd"], 2)
            one["lower_bound"] = one["lower_bound"] or bool(m.get("lower_bound"))
    unpriced = sum(c.get("unpriced_tokens") or 0 for c in costs)
    merged = sorted(models.values(), key=lambda m: (-m["usd"], m["model"]))
    return {
        "usd": round(sum(c["usd"] for c in costs), 2),
        "tokens": sum(c["tokens"] for c in costs),
        "models": merged,
        "unpriced_tokens": unpriced,
        "lower_bound": any(m["lower_bound"] for m in merged) or bool(unpriced),
        "price_date": max(c["price_date"] for c in costs),
    }


def _entry_text(e):
    outcomes = [w for w in _OUTCOME_ORDER if e["outcomes"].get(w)]
    outcomes += sorted(w for w in e["outcomes"] if w not in _OUTCOME_ORDER and e["outcomes"][w])
    usd = "$—" if e["usd"] is None else "%s%s" % (_usd_text(e["usd"]), "+" if e.get("usd_lower_bound") else "")
    models = sorted(e["models"], key=lambda m: (-m["runs"], m["model"]))
    mix = models[0]["model"] if len(models) == 1 else ", ".join(
        "%s ×%d" % (m["model"], m["runs"]) for m in models)
    if e.get("requested"):
        mix += " (req %s)" % e["requested"]
    return " · ".join([
        "%s %d run%s" % (e["type"], e["runs"], "" if e["runs"] == 1 else "s"),
        " ".join("%d %s" % (e["outcomes"][w], w) for w in outcomes),
        "%s tok" % tokens_text(e["tokens"]),
        usd, mix, duration_text(e["seconds"])])


def format_agents(entries):
    """The Agents line's text (after `**Agents**: `) for `parse_agents` entries.

    Types by cost, then tokens, largest first (agent-watch's order); `none`
    for no entry, which records a session that ran no agent.
    """
    if not entries:
        return "none"
    ordered = sorted(entries, key=lambda e: (-(e["usd"] or 0), -e["tokens"], e["type"]))
    text = "; ".join(_entry_text(e) for e in ordered)
    back, why = parse_agents(text)
    if back is None:
        raise ValueError("the summed Agents line would not read back: %s (%s)" % (why, text))
    return text


def sum_agent_lines(entry_lists):
    """Several sessions' parsed Agents lines as one list of entries.

    Per type: runs, outcomes, tokens and seconds add; the model mix adds its
    runs; dollars add over priced entries, `$—` with a priced one becoming
    `$<usd>+`, and `$—` only while no session priced the type. A line holds
    one requested model per type, so where sessions requested different ones
    the one asked for over the most runs is kept.
    """
    by_type = {}
    for entries in entry_lists:
        for e in entries or ():
            t = by_type.setdefault(e["type"], {
                "type": e["type"], "runs": 0, "outcomes": {}, "tokens": 0, "usd": None,
                "usd_lower_bound": False, "models": {}, "requested": {}, "seconds": 0})
            t["runs"] += e["runs"]
            for word, n in e["outcomes"].items():
                t["outcomes"][word] = t["outcomes"].get(word, 0) + n
            t["tokens"] += e["tokens"]
            if e["usd"] is None:
                t["usd_lower_bound"] = True
            else:
                t["usd"] = round((t["usd"] or 0.0) + e["usd"], 2)
                t["usd_lower_bound"] = t["usd_lower_bound"] or bool(e.get("usd_lower_bound"))
            for m in e["models"]:
                t["models"][m["model"]] = t["models"].get(m["model"], 0) + m["runs"]
            if e.get("requested"):
                t["requested"][e["requested"]] = t["requested"].get(e["requested"], 0) + e["runs"]
            t["seconds"] += e["seconds"]
    out = []
    for t in by_type.values():
        # `$—` alone stays `$—`: the `+` means a priced part with runs left out.
        if t["usd"] is None:
            t["usd_lower_bound"] = False
        t["models"] = [{"model": k, "runs": v} for k, v in t["models"].items()]
        asked = sorted(t["requested"].items(), key=lambda kv: (-kv[1], kv[0]))
        t["requested"] = asked[0][0] if asked else None
        out.append(t)
    return out

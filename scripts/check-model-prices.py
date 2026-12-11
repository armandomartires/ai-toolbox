#!/usr/bin/env python3
"""agent-watch's price table against Anthropic's pricing page (S019.T023).

agent-watch estimates cost from a dated table of list prices
(mods/agent-watch/claude/hooks/price.ts, PRICES): the mod never goes online
for them. This script fetches the page the table names (PRICE_SOURCE), reads
the "Model pricing" table and fails when the two differ: a row on the page
the table lacks, a row the page no longer has, or any of the five prices
(input, 5m and 1h cache writes, cache hits, output) changed. When it fails,
update PRICES and PRICES_AS_OF together, in one task.

It goes online, so it is NOT part of the hermetic tests/validate.sh. Run it by
hand before a release of agent-watch, or on a schedule. Its --self-test is
offline (a saved copy of the page's table, scripts/fixtures/model-pricing.md,
and seeded changes to it) and validate.sh runs that.

Usage: check-model-prices.py                compare with the live page
       check-model-prices.py --page FILE    compare with a saved copy
       check-model-prices.py --self-test    offline red proof
Exit:  0 the same, 1 they differ, 2 the table or the page could not be read.
"""
import os
import re
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "mods", "agent-watch", "claude", "hooks", "price.ts")
FIXTURE = os.path.join(ROOT, "scripts", "fixtures", "model-pricing.md")
FIELDS = ("input", "write5m", "write1h", "read", "output")

ROW_TS = re.compile(
    r"\{\s*id:\s*'(?P<id>[^']+)',\s*page:\s*'(?P<page>[^']+)',\s*input:\s*(?P<input>[\d.]+),\s*"
    r"write5m:\s*(?P<write5m>[\d.]+),\s*write1h:\s*(?P<write1h>[\d.]+),\s*read:\s*(?P<read>[\d.]+),\s*"
    r"output:\s*(?P<output>[\d.]+)"
)
LINK = re.compile(r"\s*\(\[[^\]]*\]\([^)]*\)\)")
PRICE = re.compile(r"\$\s*([\d,]*\.?\d+)\s*/\s*MTok")


class Unreadable(Exception):
    pass


def read_table(text):
    """PRICES as {page name: (five prices)}, and PRICE_SOURCE and PRICES_AS_OF."""
    rows = {}
    for m in ROW_TS.finditer(text):
        rows[m.group("page")] = tuple(float(m.group(f)) for f in FIELDS)
    source = re.search(r"PRICE_SOURCE\s*=\s*'([^']+)'", text)
    as_of = re.search(r"PRICES_AS_OF\s*=\s*'(\d{4}-\d{2}-\d{2})'", text)
    if not rows or source is None or as_of is None:
        raise Unreadable("price.ts: no PRICES rows, PRICE_SOURCE or PRICES_AS_OF found")
    return rows, source.group(1), as_of.group(1)


def read_page(text):
    """The page's "Model pricing" table as {model name: (five prices)}."""
    at = re.search(r"^##\s+Model pricing\s*$", text, re.M)
    if at is None:
        raise Unreadable("page: no '## Model pricing' heading")
    rows = {}
    header = None
    for line in text[at.end():].splitlines():
        line = line.strip()
        if line.startswith("## "):
            break
        if not line.startswith("|"):
            if rows:
                break
            continue
        cells = [c.strip() for c in line.strip("|").split("|")]
        if header is None:
            header = [c.lower() for c in cells]
            continue
        if set(cells[0]) <= set(":- "):
            continue
        prices = []
        for cell in cells[1:]:
            m = PRICE.search(re.sub(r"<sup>.*?</sup>", "", cell))
            prices.append(float(m.group(1).replace(",", "")) if m else None)
        if len(prices) != len(FIELDS) or None in prices:
            raise Unreadable(f"page: row {cells[0]!r} does not hold five $ / MTok prices")
        rows[LINK.sub("", cells[0]).strip()] = tuple(prices)
    expected = ["model", "base input tokens", "5m cache writes", "1h cache writes", "cache hits and refreshes", "output tokens"]
    if header != expected:
        raise Unreadable(f"page: the table's columns are {header}, not {expected}")
    if not rows:
        raise Unreadable("page: the model pricing table has no rows")
    return rows


def compare(table, page):
    """The differences, one line each; none when the two agree."""
    out = []
    for name in page:
        if name not in table:
            out.append(f"on the page, not in PRICES: {name} {page[name]}")
    for name in table:
        if name not in page:
            out.append(f"in PRICES, not on the page: {name}")
        elif table[name] != page[name]:
            diff = ", ".join(f"{f} {a:g} -> {b:g}" for f, a, b in zip(FIELDS, table[name], page[name]) if a != b)
            out.append(f"{name}: {diff}")
    return out


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "check-model-prices"})
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.read().decode("utf-8")
    except Exception as exc:  # noqa: BLE001 - any failure to fetch is the same answer
        raise Unreadable(f"could not fetch {url}: {exc}")


def run(page_text, table_text):
    table, _, as_of = read_table(table_text)
    diffs = compare(table, read_page(page_text))
    for line in diffs:
        print(f"PRICES: {line}")
    if diffs:
        print(f"PRICES: {len(diffs)} difference(s); update hooks/price.ts PRICES and PRICES_AS_OF (now {as_of}) together")
        return 1
    print(f"PRICES: the table ({len(table)} rows, as of {as_of}) matches the page")
    return 0


def self_test():
    with open(FIXTURE, encoding="utf-8") as f:
        page = f.read()
    with open(TABLE, encoding="utf-8") as f:
        table = f.read()
    cases = [
        ("the saved page", page, 0),
        ("a changed price", page.replace("| Claude Opus 5.5 | $4 / MTok", "| Claude Opus 5.5 | $5 / MTok"), 1),
        ("a row the table lacks", page.replace("| Claude Haiku 4.5 |", "| Claude Haiku 6 | $1 / MTok | $1.25 / MTok | $2 / MTok | $0.10 / MTok | $5 / MTok |\n| Claude Haiku 4.5 |"), 1),
        ("a row gone from the page", "\n".join(l for l in page.splitlines() if not l.startswith("| Claude Sonnet 4 (")), 1),
        ("no pricing table", page.replace("## Model pricing", "## Prices"), 2),
        ("a column renamed", page.replace("| 1h cache writes |", "| 1h writes |"), 2),
    ]
    failed = 0
    for name, text, want in cases:
        try:
            got = run(text, table)
        except Unreadable as exc:
            print(f"PRICES: {exc}")
            got = 2
        if got != want:
            print(f"SELF-TEST: {name}: exit {got}, expected {want}")
            failed += 1
    print("SELF-TEST: check-model-prices " + ("failed" if failed else f"ok ({len(cases)} cases)"))
    return 1 if failed else 0


def main(argv):
    if argv[1:] == ["--self-test"]:
        return self_test()
    try:
        with open(TABLE, encoding="utf-8") as f:
            table_text = f.read()
        if len(argv) == 3 and argv[1] == "--page":
            with open(argv[2], encoding="utf-8") as f:
                page_text = f.read()
        elif len(argv) == 1:
            _, source, _ = read_table(table_text)
            page_text = fetch(source)
        else:
            print(__doc__.strip().split("\n\n")[-1])
            return 2
        return run(page_text, table_text)
    except (Unreadable, OSError) as exc:
        print(f"PRICES: {exc}")
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))

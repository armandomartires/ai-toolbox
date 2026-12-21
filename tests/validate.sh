#!/usr/bin/env bash
# Mandatory validation: skill frontmatter, and MCP server shape/manifest
# integrity (ADR-0005). Requires python3 for JSON parsing.
set -euo pipefail
cd "$(dirname "$0")/.."
fail=0

command -v python3 >/dev/null 2>&1 || { echo "MISSING prerequisite: python3"; exit 1; }

# Skills: the frontmatter rules docs/development/authoring-guide.md states
# (TASK-0012, closing B-002). Parsed rather than grepped because "the
# description is a single line" is not a grep-shaped question: an earlier
# version only tested that `^name:` and `^description:` appeared somewhere,
# which passed a skill whose name disagreed with its directory — the same
# defect class that let templates leak into the registry three times.
#
# NOT checked: any SKILL.md length cap. B-002's title said "frontmatter +
# line budget", but no budget is defined in the authoring guide, any ADR,
# or AGENTS.md. Enforcing an invented number would make this gate the
# author of a requirement rather than the enforcer of one — see ADR-0008.
for f in skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  python3 scripts/check-skill-frontmatter.py "$f" "$(basename "$(dirname "$f")")" || fail=1
done

# MCP servers: exactly one shape marker per directory, and every external
# manifest must parse, carry its required keys, and — if it exposes
# destructive tools — carry a granted authorization pointing at a task
# file that actually exists (AGENTS.md, Security and secrets).

for d in mcp-servers/*/; do
  d="${d%/}"
  [ -d "$d" ] || continue
  case "$(basename "$d")" in _template) continue ;; esac

  has_py=0; has_ext=0
  [ -f "$d/pyproject.toml" ] && has_py=1
  [ -f "$d/server.json" ] && has_ext=1

  if [ "$has_py" -eq 1 ] && [ "$has_ext" -eq 1 ]; then
    echo "AMBIGUOUS SHAPE: $d has both pyproject.toml and server.json"
    fail=1
    continue
  fi
  if [ "$has_py" -eq 0 ] && [ "$has_ext" -eq 0 ]; then
    echo "NO SHAPE: $d has neither pyproject.toml nor server.json"
    fail=1
    continue
  fi
  [ "$has_ext" -eq 1 ] || continue

  python3 - "$d/server.json" "$(basename "$d")" <<'PY' || fail=1
import json, os, sys

path, dirname = sys.argv[1], sys.argv[2]
try:
    with open(path) as fh:
        m = json.load(fh)
except (json.JSONDecodeError, UnicodeDecodeError) as exc:
    print("INVALID JSON: %s: %s" % (path, exc))
    sys.exit(1)

bad = []
for key in ("name", "description", "upstream", "launch", "runtime",
            "environment", "capabilities"):
    if key not in m:
        bad.append("missing required key: %s" % key)
for parent, child in (("upstream", "registry"), ("upstream", "package"),
                      ("upstream", "version"), ("upstream", "license"),
                      ("launch", "command"), ("launch", "transport"),
                      ("runtime", "declared"), ("runtime", "tested"),
                      ("capabilities", "destructive")):
    if isinstance(m.get(parent), dict) and child not in m[parent]:
        bad.append("missing required key: %s.%s" % (parent, child))

# Template dirs are validated for schema drift but are named _template*,
# so the name-matches-directory rule cannot apply to them.
if (m.get("name") and m["name"] != dirname
        and not dirname.startswith("_")):
    bad.append("name %r does not match directory %r" % (m["name"], dirname))
cmd = m.get("launch", {}).get("command")
if cmd is not None and (not isinstance(cmd, list) or not cmd):
    bad.append("launch.command must be a non-empty array")

caps = m.get("capabilities", {})
if caps.get("destructive") is True:
    if not caps.get("destructive_tools"):
        bad.append("capabilities.destructive is true but "
                   "destructive_tools is empty")
    auth = m.get("authorization")
    if not isinstance(auth, dict) or auth.get("granted") is not True:
        bad.append("capabilities.destructive is true but "
                   "authorization.granted is not true (AGENTS.md requires "
                   "explicit human authorization in the task file)")
    else:
        for key in ("by", "date", "task"):
            if not auth.get(key):
                bad.append("authorization.%s is required when destructive"
                           % key)
        task = auth.get("task")
        if task and not os.path.isfile(task):
            bad.append("authorization.task points at a nonexistent file: %s"
                       % task)

for msg in bad:
    print("INVALID MANIFEST: %s: %s" % (path, msg))
sys.exit(1 if bad else 0)
PY
done

# AUTHORED (Python) MCP servers: the same destructive-capability assertions
# the external manifest check makes just above, plus the same .env.example
# completeness rule, read from `pyproject.toml` (TASK-0059, closing B-024).
#
# WHY THIS EXISTS: every MCP check that preceded it parses `server.json`, so
# each one effectively began `[ -f "$d/server.json" ] || continue` and an
# AUTHORED server was invisible to all of them. Every server shipped so far
# is external, so nothing ever noticed. The first authored server this repo
# will ship is a command runner — it launches ~70-minute builds, rewrites
# workbook VBA, and force-terminates processes — and under the gate as it
# stood its `authorization` block would have been PROSE NOTHING CHECKS. That
# is the authoring guide's own "Claims a component makes about its own
# wiring" defect class, occurring in the file that polices it, and it would
# have left AGENTS.md's rule ("MCP servers must not expose destructive
# capabilities without explicit human authorization in the task file") with
# no mechanical form for half the shapes.
#
# THE METADATA LIVES IN `[tool.ai-toolbox]` in pyproject.toml. Not in a
# second marker file: ADR-0005 derives the shape from which marker a
# directory holds, `AMBIGUOUS SHAPE` above fails a directory carrying both,
# and weakening that to make this check easy was closed by B-024 itself. The
# sub-tables mirror `server.json` key for key — `capabilities.destructive`,
# `capabilities.destructive_tools`, `authorization.{granted,by,date,task}`,
# `environment.<VAR>.required` — so the two shapes answer the same questions
# with the same words, in two file formats. `mcp-servers/_template/` models
# the block.
#
# HOW IT IS PARSED, and what that does and does not handle:
#   - `tomllib` (standard library, Python 3.11+). NOT grepped. The repo has
#     been bitten by parsers that silently accepted a shape they could not
#     read, and `scripts/sync-registry.sh` is the live precedent: it reads
#     the registry row with `grep '^name = '` / `grep '^description = '`,
#     first match, quotes stripped — sound only for a single-line
#     double-quoted value at column 1, and hopeless here. A grep for
#     `^destructive = false` would be satisfied by that text in a COMMENT, in
#     some unrelated `[tool.*]` table, or in a `[project]` key of the same
#     name, and would miss the value entirely if it were indented under an
#     inline table. Nesting and booleans are not grep-shaped questions.
#   - If `tomllib` is ABSENT (python3 < 3.11) this pass FAILS LOUDLY rather
#     than skipping. A gate that quietly does nothing on an older interpreter
#     is a gate that cannot fail, which is this repo's most-repeated lesson.
#     It raises the gate's floor from "python3" (AGENTS.md, Commands) to
#     python3 >= 3.11, and says so in the failure.
#
# WHAT THIS PROVES: that an authored server declares whether it is
# destructive, and that if it is, a human granted that in a task file which
# EXISTS; and that every environment variable it marks required is
# documented in .env.example.
#
# WHAT IT DOES NOT PROVE: that `destructive_tools` names the tools the server
# actually registers — nothing here imports the server, and ADR-0009 keeps
# this gate to source completeness. Nor that the authorization task file SAYS
# anything; only that it exists, exactly the limit the external check accepts.
# Nor anything about the rest of pyproject.toml — build backend, src layout,
# dependencies, entry point are all Gated **no** in the authoring guide and
# stay that way; enforcing them here would make the gate the author of a
# requirement (ADR-0008).
#
# THE `_template*` CARVE-OUT IS SPLIT, deliberately, and the split is not the
# one every other loop makes:
#   - The DESTRUCTIVE half runs on templates too. That is parity with the
#     external manifest check above, which validates `_template-external/
#     server.json` for schema drift and carves out only the
#     name-matches-directory rule, because that rule cannot apply to a
#     `_template*` name. No rule in this half is name-derived, so nothing
#     needs carving out — and the template is what every authored server is
#     copied from, so a template that could not pass this gate would ship the
#     defect to the first server that copied it.
#   - The .env.example half SKIPS templates, matching the external
#     .env.example loop below, which skips them because `_template-external`
#     declares a required variable and would otherwise demand a .env.example
#     entry for a server nobody runs.
python3 - <<'PY' || fail=1
import glob, os, re, sys

try:
    import tomllib
except ModuleNotFoundError:
    print("MISSING prerequisite: python3 >= 3.11 (tomllib). The authored-MCP "
          "gate parses pyproject.toml and refuses to skip silently — a check "
          "that cannot fail is worse than no check, because it is still "
          "trusted.")
    raise SystemExit(1)

# Read once. A missing .env.example is reported by its own check further
# down; here it simply documents nothing, so required variables are reported
# rather than waved through.
try:
    with open(".env.example", encoding="utf-8") as fh:
        env_body = fh.read()
except OSError:
    env_body = ""
# Assignment at line start, so a variable named only inside a comment does
# not count as documented — the same rule the external loop applies.
documented = set(re.findall(r"(?m)^([A-Z_][A-Z0-9_]*)=", env_body))

bad = []      # INVALID AUTHORED MANIFEST
undoc = []    # UNDOCUMENTED ENV

for path in sorted(glob.glob("mcp-servers/*/pyproject.toml")):
    d = os.path.dirname(path)
    base = os.path.basename(d)
    # A directory holding both markers is already reported as AMBIGUOUS
    # SHAPE above; reporting it twice would just be noise.
    if os.path.isfile(os.path.join(d, "server.json")):
        continue

    try:
        with open(path, "rb") as fh:
            data = tomllib.load(fh)
    except tomllib.TOMLDecodeError as exc:
        bad.append("%s: does not parse as TOML: %s" % (path, exc))
        continue

    tool = data.get("tool")
    meta = tool.get("ai-toolbox") if isinstance(tool, dict) else None
    if not isinstance(meta, dict):
        bad.append("%s: missing required table [tool.ai-toolbox] — an "
                   "authored server declares its capabilities there, exactly "
                   "as an external one declares them in server.json. Without "
                   "it this server would be the only shape that can expose "
                   "destructive tools with nothing checking its "
                   "authorization (B-024). Copy the block from "
                   "mcp-servers/_template/pyproject.toml." % path)
        continue

    caps = meta.get("capabilities")
    if not isinstance(caps, dict) or "destructive" not in caps:
        bad.append("%s: missing required key: "
                   "tool.ai-toolbox.capabilities.destructive" % path)
        caps = {}
    elif not isinstance(caps["destructive"], bool):
        # TOML has real booleans, so a string "true" here is an author who
        # meant a boolean and got a truthy value that no branch below reads
        # the way they expect.
        bad.append("%s: tool.ai-toolbox.capabilities.destructive must be a "
                   "TOML boolean (true/false), not %r"
                   % (path, caps["destructive"]))

    if caps.get("destructive") is True:
        if not caps.get("destructive_tools"):
            bad.append("%s: capabilities.destructive is true but "
                       "destructive_tools is empty" % path)
        auth = meta.get("authorization")
        if not isinstance(auth, dict) or auth.get("granted") is not True:
            bad.append("%s: capabilities.destructive is true but "
                       "authorization.granted is not true (AGENTS.md requires "
                       "explicit human authorization in the task file)" % path)
        else:
            for key in ("by", "date", "task"):
                if not auth.get(key):
                    bad.append("%s: authorization.%s is required when "
                               "destructive" % (path, key))
            task = auth.get("task")
            if task and not os.path.isfile(task):
                bad.append("%s: authorization.task points at a nonexistent "
                           "file: %s" % (path, task))

    if base.startswith("_template"):
        continue

    env = meta.get("environment")
    if env is not None and not isinstance(env, dict):
        bad.append("%s: tool.ai-toolbox.environment must be a table of "
                   "<VAR> tables" % path)
        env = {}
    for k, v in sorted((env or {}).items()):
        if isinstance(v, dict) and v.get("required") and k not in documented:
            undoc.append("%s requires '%s' but .env.example does not list it"
                         % (path, k))

for msg in bad:
    print("INVALID AUTHORED MANIFEST: %s" % msg)
for msg in undoc:
    print("UNDOCUMENTED ENV: %s" % msg)
sys.exit(1 if (bad or undoc) else 0)
PY

# Loops: frontmatter name/description, name matches directory, and the
# three structural sections. A loop without exit conditions is an
# unbounded instruction, which is the failure mode worth catching.
for f in loops/*/loop.md; do
  [ -f "$f" ] || continue
  d=$(dirname "$f")
  base=$(basename "$d")
  name=$(awk '/^name:/{sub(/^name: */,"");print;exit}' "$f")
  [ -n "$name" ] || { echo "MISSING name: $f"; fail=1; }
  grep -q '^description:' "$f" || { echo "MISSING description: $f"; fail=1; }
  # The registry renders description into one cell, exactly as for skills and
  # agents. This was the weakest description test in the file — presence only,
  # so a folded scalar or an empty value passed. Same defect TASK-0039 found.
  ldesc=$(awk '/^description:/{sub(/^description: */,"");print;exit}' "$f")
  # Strip one layer of matching quotes, so `description: ""` and
  # `description: '>-'` are judged on their content rather than their
  # punctuation. The skills check does this via its scalar() helper; doing it
  # here too is what keeps the two categories' rules actually identical.
  case "$ldesc" in
    \"*\") ldesc=${ldesc#\"}; ldesc=${ldesc%\"} ;;
    \'*\') ldesc=${ldesc#\'}; ldesc=${ldesc%\'} ;;
  esac
  # A following indented, non-comment line is a YAML continuation, so the
  # value is not a single line. The registry renders it into one cell.
  ldesc_next=$(awk '/^description:/{getline nxt; print nxt; exit}' "$f")
  case "$ldesc_next" in
    [' 	']*)
      case "$(printf '%s' "$ldesc_next" | sed 's/^[ \t]*//')" in
        ""|'#'*) ;;   # blank or comment ends the value
        *) echo "MULTILINE description: $f — description must be a single line, so the registry renders it into one cell"
           fail=1 ;;
      esac ;;
  esac
  case "$ldesc" in
    "") echo "EMPTY description: $f"; fail=1 ;;
    ">"|">-"|">+"|"|"|"|-"|"|+")
      echo "FOLDED description: $f declares the bare block sigil '$ldesc' — the registry would render the sigil and drop the text"
      fail=1 ;;
  esac
  case "$base" in
    _template*) ;;   # templates are named _template*, so cannot match
    *) [ -z "$name" ] || [ "$name" = "$base" ] || {
         echo "NAME MISMATCH: $f declares '$name' but directory is '$base'"
         fail=1; } ;;
  esac
  for section in Trigger Steps "Exit conditions"; do
    grep -q "^## ${section}\$" "$f" || {
      echo "MISSING SECTION '## ${section}': $f"; fail=1; }
  done
done

# Stale loop text (TASK-0270). A loop that calls landed work pending, or a role
# "named here before it exists", misdescribes the repository to the agent that
# follows it. Whitespace is normalised first (newlines and runs of blanks become
# one space) because a phrase that wraps across a line break escapes a per-line
# grep; that is exactly how "before it exists" went unseen. Scoped to
# loops/*/loop.md so a legitimate quotation elsewhere is not caught.
for f in loops/*/loop.md; do
  [ -f "$f" ] || continue
  flat=$(tr '\r\n\t' '   ' < "$f" | tr -s ' ')
  for phrase in 'Until TASK-0045' 'before it exists'; do
    case "$flat" in
      *"$phrase"*) echo "STALE LOOP TEXT: $f says '$phrase' — state present behaviour"; fail=1 ;;
    esac
  done
done

# Mods: manifest, hooks modules, contract and README, per harness folder
# (ADR-0040, ADR-0054, TASK-0177).
# Shape only and offline; the mods' own tests need a `claude` that supports
# mods, so they run in tests/test-mods.sh, outside the gate. The API types
# Claude Code lays into a loaded mod are generated per CLI version and
# ignored; one tracked would go stale on the next CLI update.
if ! MODS_OUT="$(python3 scripts/check-mods.py 2>&1)"; then
  printf '%s\n' "$MODS_OUT"
  fail=1
fi
# Rule 7's own cases: a differing design.tsx copy, or a drawing mod without
# one, must fail (ADR-0043, TASK-0188).
if ! CHECK_MODS_OUT="$(bash tests/test-check-mods.sh 2>&1)"; then
  printf '%s\n' "$CHECK_MODS_OUT"
  fail=1
fi
if [ -n "$(git ls-files 'mods/*/claude/.claude-plugin/types/*')" ]; then
  echo "MOD SHAPE: generated types are tracked under mods/*/claude/.claude-plugin/types/ — git rm --cached them"
  fail=1
fi

# Wiring claims in shipped scripts. A script that claims a named runner in
# THIS repository executes it must actually be referenced by that runner. The
# rule is defined in docs/development/authoring-guide.md under "Claims a
# component makes about its own wiring", written there first so this gate
# enforces a requirement rather than authoring one (ADR-0008).
#
# WHY THIS EXISTS: TASK-0046 found twelve false claims in one new skill, each
# an assertion about the artifact's own structure that the artifact falsified.
# The worst (W1) was a script header stating it "is run from
# tests/validate.sh" when NOTHING in the repo ran it — an artifact claiming
# to be enforced while inert. Five review rounds each found a different
# instance by reading; nothing mechanical could.
#
# SCOPE: skills/*/scripts/* only — the file type W1 occurred in, and the only
# one where "is this run?" is a meaningful question, because only a script can
# be run. An earlier version of this check also scanned SKILL.md, loop.md and
# agent.md and was VACUOUS for all three: it tested whether the runner's text
# contained the claiming file's path or basename, and validate.sh legitimately
# contains the strings "skills/*/SKILL.md", "loops/*/loop.md" and
# "agents/*/agent.md" in its own loop headers — so every .md claim auto-passed.
# Verified by injecting a false claim into a SKILL.md and watching the gate
# return 0. A check that cannot fail is worse than no check, because it is
# still trusted.
#
# WHAT THIS PROVES: that a positive wiring claim in a shipped script names a
# runner whose text contains that script's path.
# WHAT IT DOES NOT PROVE: that the runner invokes it usefully, on the right
# input, or at the right time. Nothing about .md prose — including
# templates/change-record.md, where two of the twelve false claims lived. And
# nothing about the REST of the class: "every gate maps to a field", "so it
# cannot drift" and "never restated" are not mechanically decidable. Do not
# extend this by pattern-matching prose for meaning; a check that guesses
# fires on correct text and gets deleted.
#
# THREE EXEMPTIONS, each verified necessary against a real false positive:
#   1. Negative claims — "NOT run from tests/validate.sh", "Nothing in this
#      repository runs this script". They assert an ABSENCE, which is what the
#      positive branch would otherwise verify.
#   2. Discussion — "Example of a bad claim: ...", "would be false",
#      "do not write". Observed firing on a comment that explained the rule,
#      which is the fires-on-correct-text failure mode that gets a check
#      deleted rather than fixed.
#   3. Quoted claims — an odd number of quotes before the runner path means
#      the claim is being shown, not made.
# The exemptions are why this check is worth having; they are also its ceiling.
# A false claim phrased to look like discussion passes. That is the accepted
# limit of judging polarity from prose, and the reason the rest of the class
# is left to reading rather than pattern-matched here.
#
# An unwired script is not a defect (skills/ansible-ops/ ships one
# deliberately — the mandatory gate must stay offline and hermetic, ADR-0007);
# claiming to be wired when you are not is the defect.
#
# COST, measured rather than assumed. This pass alone: ~43 ms, scanning the
# 3 shipped scripts. All three checks added by this change, end to end on a
# native filesystem: 476 ms baseline -> ~540 ms. The gate stays sub-second
# where ADR-0009 measured it (0.366 s) and on any native checkout.
#
# On a /mnt/c WSL working copy the whole gate runs ~920 ms BEFORE this change
# and ~1000 ms after — the Windows filesystem bridge, not this pass, is the
# cause. Measure on a native path before concluding a check is expensive, and
# do not delete checks to buy back time the filesystem is spending.
python3 - <<'PY' || fail=1
import glob, os, re, sys

# A claim that some named runner executes this file. Captures the runner path
# and the words around it, so polarity can be judged.
CLAIM = re.compile(
    r"(?P<lead>[^.\n]{0,80}?)"
    r"\b(?:run|runs|invoked|invokes|executed|executes|called|calls)\b"
    r"(?P<mid>[^.\n]{0,40}?)"
    r"`(?P<runner>tests/validate\.sh|\.githooks/pre-commit"
    r"|scripts/[A-Za-z0-9_.\-]+\.sh)`"
)
# Polarity markers. A negative claim asserts absence and needs no check.
NEG = re.compile(r"\b(?:not|never|nothing|no|neither|nor|without|cannot|"
                 r"can't|unwired|un-wired)\b", re.I)
# Text that is TALKING ABOUT wiring claims rather than making one. Verified
# necessary: a comment reading `Example of a bad claim: writing "run from
# tests/validate.sh" when nothing does` fired this check, which is the
# fires-on-correct-text failure mode that gets a check deleted. A quoted or
# hypothetical claim is discussion, so it is exempt.
DISCUSSION = re.compile(r"\b(?:example|e\.g\.|counter-?example|hypothetic|"
                        r"claim(?:s|ed|ing)?\s+that|wrongly|falsely|"
                        r"incorrectly|would be|do not write|don't write|"
                        r"instead of|rather than)\b", re.I)

runner_cache = {}


def runner_text(path):
    if path not in runner_cache:
        try:
            with open(path, encoding="utf-8") as fh:
                runner_cache[path] = fh.read()
        except OSError:
            runner_cache[path] = None
    return runner_cache[path]


bad = []
for path in sorted(glob.glob("skills/*/scripts/*")):
    if "_template" in path or not os.path.isfile(path):
        continue
    with open(path, encoding="utf-8") as fh:
        body = fh.read()
    for n, line in enumerate(body.split("\n"), 1):
        for m in CLAIM.finditer(line):
            context = m.group("lead") + " " + m.group("mid")
            if NEG.search(context) or DISCUSSION.search(line):
                continue
            # A claim inside a quoted string is being shown, not made.
            before = line[:m.start("runner")]
            if before.count('"') % 2 == 1 or before.count("'") % 2 == 1:
                continue
            rp = m.group("runner")
            text = runner_text(rp)
            if text is None:
                bad.append("%s:%d claims it is run from %s, which does not "
                           "exist" % (path, n, rp))
            elif path not in text:
                # Full path only. A basename test would be satisfied by the
                # runner merely mentioning a glob that happens to match.
                bad.append("%s:%d claims it is run from %s, but that file "
                           "never references it — write 'NOT run from %s' if "
                           "it is deliberately unwired" % (path, n, rp, rp))

for msg in bad:
    print("FALSE WIRING CLAIM: %s" % msg)
sys.exit(1 if bad else 0)
PY

# Assets a skill script declares must EXIST and be TRACKED.
#
# WHY THIS EXISTS: TASK-0122 added `dashboard.html` and `docs/dashboard.html`
# to .gitignore so a generated dashboard could not be committed. A gitignore
# pattern without a leading slash matches at EVERY depth, so `dashboard.html`
# also matched the generator's own shell template at
# skills/project-workflow/assets/dashboard.html. `git add -A` skipped it in
# silence, the commit went green, `git status` stayed clean, and the skill
# shipped unable to run from a fresh clone -- `missing asset dashboard.html`.
# It was found by cloning the repo, not by any gate. Nothing in this file
# could see it, because every check here reads the WORKING TREE, where the
# file was present the whole time.
#
# That is the worst shape a defect can have here: invisible locally, fatal to
# every consumer, and green at every step.
#
# WHAT THIS PROVES: that every path a shipped skill script passes to a
# literal asset("...") call exists on disk and, when git is available, is
# tracked by it.
# WHAT IT DOES NOT PROVE: anything about an asset resolved through a
# variable, a glob or a computed name -- only literal calls are visible to a
# regex, and guessing at the rest fires on correct code. Nor that the asset's
# CONTENT is right; that is the component's own checker's job.
#
# The tracked half degrades rather than lying: outside a git work tree it
# announces that it could not run instead of passing silently, and the
# exists half still runs. A gate that cannot fail is worse than no gate.
python3 - <<'ASSETS' || fail=1
import glob
import os
import re
import subprocess
import sys

# Only a literal call. asset(name) with a variable is invisible here, and
# deliberately so -- see the header.
CALL = re.compile(r'\basset\(\s*"([^"]+)"\s*\)')

tracked = None
try:
    inside = subprocess.run(["git", "rev-parse", "--is-inside-work-tree"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if inside.returncode == 0 and inside.stdout.strip() == b"true":
        out = subprocess.run(["git", "ls-files"], stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, check=True)
        tracked = set(out.stdout.decode("utf-8", "replace").split("\n"))
except (OSError, subprocess.SubprocessError):
    tracked = None

bad = []
for found in sorted(glob.glob("skills/*/scripts/*")):
    # `glob` returns OS-native separators, so on Windows these come back
    # backslash-separated. Normalising here fixes two separate faults, and the
    # first of them took the WHOLE GATE down rather than failing a check:
    #
    #   1. `path.split("/")[1]` yielded a one-element list and raised
    #      IndexError, so validate.sh exited 1 on any Windows checkout with no
    #      indication of which check had died.
    #   2. `rel` is compared against `git ls-files`, which always emits forward
    #      slashes -- so every declared asset would have been reported NOT
    #      TRACKED even once the split was fixed. A check that reports a
    #      correct repository as broken gets disabled.
    #
    # CI runs on Linux, which is why neither was ever visible there.
    path = found.replace(os.sep, "/")
    if "_template" in path or not os.path.isfile(path):
        continue
    with open(path, encoding="utf-8", errors="replace") as fh:
        body = fh.read()
    skill = path.split("/")[1]
    for m in CALL.finditer(body):
        rel = "skills/%s/assets/%s" % (skill, m.group(1))
        if not os.path.exists(rel):
            bad.append("%s declares asset %s, which does not exist"
                       % (path, rel))
        elif tracked is not None and rel not in tracked:
            bad.append("%s declares asset %s, which exists but is NOT TRACKED "
                       "by git -- a .gitignore pattern is swallowing it, so a "
                       "fresh clone cannot run this script. Anchor the pattern "
                       "with a leading slash and `git add` the file"
                       % (path, rel))

if tracked is None:
    print("NOTICE: not a git work tree - declared assets were checked for "
          "existence only, not for being tracked")

for msg in bad:
    print("UNTRACKED ASSET: %s" % msg)
sys.exit(1 if bad else 0)
ASSETS

# A tracked file with a shebang must be recorded EXECUTABLE by git.
#
# WHY THIS EXISTS: this repository is developed on a /mnt/c WSL checkout,
# where `core.filemode` is false. `chmod +x` therefore changes nothing git can
# see, and the drvfs mount reports every file as executable anyway -- so a
# script that git records as 100644 runs perfectly here and fails everywhere
# else. TASK-0014 already documented one face of this trap for the hook; this
# is the other.
#
# WHAT IT COST: scripts/sync-decision-standard.sh went in at 100644, and
# tests/validate.sh invokes it WITHOUT an interpreter prefix. Every CI run
# since has failed at `STANDARD: scripts/sync-decision-standard.sh failed`,
# for at least fourteen consecutive commits, while this gate passed locally
# every time and validate.yml's header said `STATUS: VERIFIED`. Eleven tracked
# scripts were in that state when this check was written, including three
# added the same day. Reproduced by cloning to ext4 and running the gate: the
# CI message appears verbatim.
#
# A second opinion that has been failing unnoticed is the ADR-0009 shape
# again -- not a check that broke, a check whose failure nobody could see.
#
# WHAT THIS PROVES: that every tracked file beginning `#!` is mode 100755 in
# the index, so it runs on a filesystem where the bit means something.
# WHAT IT DOES NOT PROVE: that a file WITHOUT a shebang does not need to be
# executable, or that an executable one is correct. Shebang-implies-runnable
# is the rule with no carve-outs, which is the only kind that survives.
python3 - <<'MODES' || fail=1
import os
import subprocess
import sys

try:
    inside = subprocess.run(["git", "rev-parse", "--is-inside-work-tree"],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if inside.returncode != 0 or inside.stdout.strip() != b"true":
        raise OSError("not a work tree")
    out = subprocess.run(["git", "ls-files", "-s"], stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, check=True)
except (OSError, subprocess.SubprocessError):
    print("NOTICE: not a git work tree - recorded file modes were not checked")
    sys.exit(0)

bad = []
for line in out.stdout.decode("utf-8", "replace").split("\n"):
    if not line.strip():
        continue
    meta, _, path = line.partition("\t")
    mode = meta.split()[0]
    if mode not in ("100644", "100755"):
        continue                      # symlink, submodule: not our business
    try:
        with open(path, "rb") as fh:
            if fh.read(2) != b"#!":
                continue
    except OSError:
        continue
    if mode != "100755":
        bad.append(path)

for path in bad:
    print("NOT EXECUTABLE: %s has a shebang but git records it 100644 - it "
          "will fail to run anywhere core.filemode is honoured. Fix with "
          "`git update-index --chmod=+x %s` (plain chmod does nothing on a "
          "core.filemode=false checkout)" % (path, path))
sys.exit(1 if bad else 0)
MODES

# Agents: the frontmatter rules docs/development/authoring-guide.md states
# under "Agents", mirrored here so guide and gate cannot drift (ADR-0008).
# Parsed with python3, never grepped: an agent body IS a system prompt and
# may legitimately discuss `description:` or `permission:` in prose or an
# example, so a grep would fail the first role whose prompt explains the
# schema.
#
# Iterates DIRECTORIES, not agents/*/agent.md, so a role directory holding
# a misnamed file is reported rather than silently skipped — the same rule
# the handover check applies, because a renaming scheme must not be able to
# disable a check.
#
# WHAT THIS PROVES: agents/<role>/agent.md parses, carries its required
# keys, names a valid mode, and draws its capability profile from the
# closed vocabulary the guide defines.
#
# WHAT THIS DOES NOT PROVE: that any emitted per-client agent file exists,
# is current, or grants the permissions the profile intended. Emission
# produces a copy whose freshness nothing here can verify, and ADR-0018
# clause 4 forbids adding such a check: "anyone who later fixes this by
# checking the deployed copy breaks every fresh clone and CI." Per ADR-0009,
# this gate checks SOURCE COMPLETENESS only. Do not add a check that reads
# ~/.claude/agents/ or ~/.config/opencode/agents/.
#
# NOT checked: any agent.md length cap or description byte limit. No budget
# is defined in the authoring guide (which says so explicitly), so enforcing
# one would make this gate the author of a requirement — ADR-0008 again.
for d in agents/*/; do
  d="${d%/}"
  [ -d "$d" ] || continue
  base=$(basename "$d")

  # Report, never skip. A directory under agents/ that holds no agent.md is
  # either a mistake or a rename that would disable this check.
  if [ ! -f "$d/agent.md" ]; then
    echo "MISSING agent.md: $d (found: $(ls -A "$d" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'))"
    fail=1
    continue
  fi

  python3 - "$d/agent.md" "$base" <<'PY' || fail=1
import re, sys

path, dirname = sys.argv[1], sys.argv[2]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().split("\n")

bad = []

# The closed capability vocabulary from the authoring guide's Agents
# section. Closed on purpose: an unknown term is a term the emitter has no
# mapping for, and ADR-0018 clause 8 requires emission to refuse rather
# than silently drop it. A typo must fail here, not degrade there.
VOCAB = {
    "read-only", "no-delegation", "delegation-allowlist", "no-webfetch",
    "worktree-only", "test-files-only", "bash-allowlist", "test-allowlist",
    "no-bash", "no-bypass", "no-force-push", "push-requires-confirmation",
    "webfetch-requires-confirmation",
}

# Terms that write a `bash` permission rule. `no-bash` denies the whole tool,
# so pairing it with any of these is a contradiction rather than a
# refinement — and under OpenCode's last-match-wins resolution the EMITTED
# ORDER would silently decide which one won. Rejected here instead.
BASH_SHAPING = {"bash-allowlist", "test-allowlist", "no-force-push",
                "no-bypass", "push-requires-confirmation"}
MODES = {"primary", "subagent"}
# Values that are REAL in a client and REJECTED here, kept separate from the
# unknown-string case so the message says which it is (TASK-0058, discharging
# ADR-0022 clause 5.2; the message wording is TASK-0059's half).
#
# WHY THIS DISTINCTION IS WORTH A TABLE: `mode 'all' is not one of: primary,
# subagent` reads like a caught typo. `all` is not a typo — OpenCode accepts
# it, `opencode agent list` reports it beside `(primary)` and `(subagent)`,
# and `--agent` selects such a role correctly (TASK-0055). An author who has
# just watched it work in OpenCode and is then told it is "not one of" the
# valid values will reasonably conclude this gate is out of date and widen
# MODES. The rejection has to argue its own case at the point it fires.
#
# MODES itself is unchanged: `all` was rejected, not admitted.
REJECTED_MODES = {
    "all": "OpenCode accepts 'all' and this repo rejects it deliberately: "
           "'all' means BOTH primary and subagent, so a role carrying "
           "'delegation-allowlist' would have that boundary enforced or "
           "silently widened depending on how it happened to be invoked, "
           "which no reader can determine from the file. Nothing in this "
           "repo needs it, and what 'all' does beyond selection is untested. "
           "Do not widen MODES to make this pass — see "
           "docs/development/authoring-guide.md, \"`mode: all` is rejected "
           "on purpose, not overlooked\", which states what would reopen it",
}
CLIENTS = {"claude-code", "opencode", "codex"}

if not lines or lines[0].strip() != "---":
    bad.append("frontmatter must open with '---' on line 1")
    fm = []
else:
    try:
        end = next(i for i, l in enumerate(lines[1:], 1) if l.strip() == "---")
        fm = lines[1:end]
        body = "\n".join(lines[end + 1:])
    except StopIteration:
        bad.append("frontmatter is not terminated by a closing '---'")
        fm = []
        body = ""
if not fm:
    body = ""


def scalar(key):
    """Value of a top-level key, plus how many lines it spans."""
    for i, line in enumerate(fm):
        m = re.match(r"^%s:(.*)$" % re.escape(key), line)
        if not m:
            continue
        val = m.group(1).strip()
        span = 1
        for cont in fm[i + 1:]:
            if cont.strip() and cont[0] in " \t" and not cont.strip().startswith("#"):
                span += 1
            else:
                break
        if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
            val = val[1:-1]
        return val, span
    return None, 0


def seq(key):
    """Items of a top-level block sequence, or None if the key is absent."""
    for i, line in enumerate(fm):
        if not re.match(r"^%s:\s*$" % re.escape(key), line):
            continue
        items = []
        for cont in fm[i + 1:]:
            if not cont.strip() or cont.strip().startswith("#"):
                break
            if not cont[0] in " \t":
                break
            m = re.match(r"^\s+-\s+(.*)$", cont)
            if not m:
                break
            items.append(m.group(1).strip().strip("\"'"))
        return items
    return None


name, _ = scalar("name")
if name is None:
    bad.append("missing required key: name")
elif not name:
    bad.append("key 'name' is empty")
elif not dirname.startswith("_template") and name != dirname:
    # Templates are named _template*, so the rule cannot apply to them —
    # the same carve-out the skill, MCP and loop checks already make.
    bad.append("name '%s' does not match directory '%s'" % (name, dirname))

desc, desc_span = scalar("description")
if desc is None:
    bad.append("missing required key: description")
elif not desc:
    bad.append("key 'description' is empty")
elif desc_span > 1 or desc in (">", ">-", "|", "|-", ">+", "|+"):
    # The registry renders description into a single table cell. A folded
    # scalar reaches it as the literal sigil ">-" with the text dropped,
    # and the row still has the right column count, so the registry
    # integrity check cannot see it (observed in TASK-0039).
    bad.append("description must be a single line, not a folded/block scalar")

mode, _ = scalar("mode")
if mode is None:
    bad.append("missing required key: mode")
elif mode in REJECTED_MODES:
    bad.append("mode '%s' is a real client value this repo REJECTS ON "
               "PURPOSE, not an unrecognised string. %s"
               % (mode, REJECTED_MODES[mode]))
elif mode not in MODES:
    # Not inferred: OpenCode has an explicit mode field, Claude Code has
    # none, so the emitter must be told rather than guess.
    bad.append("mode '%s' is not one of: %s" % (mode, ", ".join(sorted(MODES))))

caps = seq("capabilities")
if caps is None:
    bad.append("missing required key: capabilities")
elif not caps:
    bad.append("key 'capabilities' is empty")
else:
    for c in caps:
        if c not in VOCAB:
            bad.append("capability '%s' is not in the vocabulary (see "
                       "authoring-guide.md 'Agents')" % c)

clients = seq("clients")
if clients is None:
    bad.append("missing required key: clients")
elif not clients:
    bad.append("key 'clients' is empty")
else:
    for c in clients:
        if c not in CLIENTS:
            bad.append("client '%s' is not one of: %s"
                       % (c, ", ".join(sorted(CLIENTS))))

# delegation-allowlist is the one parameterised term: its argument lives in
# `delegates_to` rather than inside `capabilities`, because every other
# vocabulary entry is a plain string. Checked in BOTH directions so neither
# half can drift from the other.
delegates = seq("delegates_to")
has_allowlist = bool(caps) and "delegation-allowlist" in caps
if has_allowlist:
    if delegates is None:
        # seq() reads block sequences (`- item` on following lines) only, so
        # an inline flow list (`delegates_to: [a, b]`) also lands here. That
        # is the safe direction — it fails loudly rather than emitting an
        # agent with an allowlist nobody parsed — but the message has to say
        # so, or the author reads "missing" while looking at a present key.
        bad.append("capability 'delegation-allowlist' requires a "
                   "'delegates_to' block list naming the roles it may "
                   "invoke (one '- name' per line; inline [a, b] form is "
                   "not read)")
    elif not delegates:
        bad.append("key 'delegates_to' is empty — an allowlist that allows "
                   "nothing is 'no-delegation'")
    # Claude Code honours an Agent(...) allowlist ONLY for a main-thread
    # agent; in a subagent definition the type list is IGNORED, so the
    # subagent gets unrestricted spawning instead. Emitting that would be
    # silent widening — the failure ADR-0018 clause 8 forbids.
    if mode is not None and mode != "primary":
        bad.append("capability 'delegation-allowlist' requires mode: "
                   "primary (Claude Code ignores a subagent's allowlist, "
                   "which would silently widen it)")
    if caps and "no-delegation" in caps:
        bad.append("capabilities 'delegation-allowlist' and "
                   "'no-delegation' contradict each other")

elif delegates is not None:
    bad.append("key 'delegates_to' is present without capability "
               "'delegation-allowlist' — it would have no effect")

# `no-bash` denies the bash tool outright, so pairing it with any term that
# SHAPES bash is a contradiction rather than a refinement — and under
# OpenCode's last-match-wins resolution the emitted order would silently
# decide which one applied.
#
# Kept clear of the delegation if/elif chain above deliberately: an earlier
# version of this check was inserted between that chain's last `bad.append`
# and its `elif`, which re-bound the `elif` to the new `if` and made every
# role carrying `delegates_to` fail with "present without capability
# 'delegation-allowlist'". The gate caught it on `designer-manager`
# immediately, which is the argument for running it rather than reading it.
if caps and "no-bash" in caps:
    clash = sorted(BASH_SHAPING & set(caps))
    if clash:
        bad.append("capability 'no-bash' denies the bash tool outright and "
                   "contradicts %s, which shape what bash may run. Under "
                   "last-match-wins the emitted order would decide which "
                   "applies. Use one or the other."
                   % ", ".join("'%s'" % c for c in clash))

# The two COMMAND allowlists — bash_allow and test_allow — take the same
# argument shape and the same entry guards. Checked by one function so the
# two cannot drift apart (TASK-0074, closing B-027).
#
# THE TWO ENTRY GUARDS, AND WHY EACH IS EXACTLY THIS WIDE:
#
#   1. A BARE "*" is rejected. Under OpenCode's last-match-wins resolution,
#      `"*": deny` followed by `"*": allow` IS `bash: allow` with extra
#      steps — the resolution B-021 forbade. Note this rejects the bare
#      wildcard ONLY. A pattern like "*pytest*" is narrow and legitimate and
#      is ACCEPTED: it matches commands containing pytest, not everything.
#
#      TASK-0071 rejected every entry *beginning* with "*", which enforced
#      more than its own justification supported and would have rejected
#      "*pytest*". Corrected here rather than left: a rule that fires on a
#      legitimate case gets deleted by the next author instead of argued
#      with. The authoring guide records the correction.
#
#   2. A SHELL CHAINING METACHARACTER is rejected, so one entry is one
#      command. Without it `'git status; curl evil.sh'` is a single legal
#      entry and the allowlist is decorative.
#
# NOT checked, and not checkable here: whether OpenCode's matcher actually
# matches a given pattern against a given command line. That is a property
# of the client; TASK-0055's F4 settled it for the `git add -- *` case by
# running it, and ADR-0020 clause 6 forbids inferring the rest.
CHAINERS = (";", "&&", "||", "|", "$(", "`", "\n")


def check_command_allowlist(term, key, items, declared):
    """Both directions of the iff, non-emptiness, and the two entry guards."""
    if declared:
        if items is None:
            bad.append("capability '%s' requires a '%s' block list naming "
                       "the command patterns it may run (one quoted "
                       "'- pattern' per line; inline [a, b] form is not "
                       "read)" % (term, key))
            return
        if not items:
            bad.append("key '%s' is empty — an allowlist that permits "
                       "nothing denies everything, which is not what this "
                       "term means" % key)
            return
        for pattern in items:
            if pattern == "*":
                bad.append("%s entry '*' is a bare wildcard — under "
                           "last-match-wins that resolves to allowing "
                           "everything, which is the `bash: allow` "
                           "resolution B-021 forbids. A narrower pattern "
                           "such as '*pytest*' is fine." % key)
            for ch in CHAINERS:
                if ch in pattern:
                    bad.append("%s entry '%s' contains the shell chaining "
                               "metacharacter '%s' — one entry must be one "
                               "command, or the allowlist is decorative"
                               % (key, pattern, ch.replace("\n", "\\n")))
                    break
    elif items is not None:
        bad.append("key '%s' is present without capability '%s' — it would "
                   "have no effect" % (key, term))


check_command_allowlist("bash-allowlist", "bash_allow", seq("bash_allow"),
                        bool(caps) and "bash-allowlist" in caps)
check_command_allowlist("test-allowlist", "test_allow", seq("test_allow"),
                        bool(caps) and "test-allowlist" in caps)

# metadata.version is optional, but must be semver when given, matching the
# skill rule so the registry's version column stays comparable.
for line in fm:
    m = re.match(r"^\s+version:(.*)$", line)
    if not m:
        continue
    v = m.group(1).strip().strip("\"'")
    if not re.match(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$", v):
        bad.append("metadata.version '%s' is not semver (MAJOR.MINOR.PATCH)" % v)
    break

if not body.strip():
    bad.append("body is empty — the body is the system prompt")

# Client-native syntax is forbidden in a role file (ADR-0018 clause 2). This
# is the one rule whose violation silently defeats the whole one-source
# mechanism: a `permission:` block reaches Claude Code, is parsed as an
# unknown key, and is DISCARDED WITHOUT A WARNING, leaving the denied tools
# in the agent's pool (observed by fixture in TASK-0036).
#
# Checked against FRONTMATTER KEYS ONLY, at line start. The body is a system
# prompt and may legitimately name these keys while explaining why they are
# forbidden — the template itself did exactly that during TASK-0037.
for forbidden in ("permission", "disallowedTools", "tools", "permissionMode"):
    for line in fm:
        if re.match(r"^%s:" % re.escape(forbidden), line):
            bad.append("forbidden client-native key '%s:' — capability "
                       "boundaries go in 'capabilities' as abstract terms"
                       % forbidden)
            break

for msg in bad:
    print("INVALID AGENT: %s: %s" % (path, msg))
sys.exit(1 if bad else 0)
PY
done

# A delegate must exist, and must be emitted for every client its CALLER is
# emitted for (TASK-0075, closing B-028).
#
# WHY THIS IS A SEPARATE PASS: it is the only agent rule that is CROSS-ROLE.
# The per-role loop above cannot see other roles, and this defect is invisible
# from inside either file — designer-manager is valid, git-ops is valid, and
# the pair is broken.
#
# WHY IT EXISTS, from evidence rather than analogy (TASK-0056, claude 2.1.246):
# Claude Code validates the top-level `--agent` LOUDLY (exit 1, names the
# available agents) and does NOT validate names inside an agent definition's
# `tools: Agent(...)` allowlist. A dead delegate there is silent - a control
# fixture naming only an absent delegate produced 0 bytes of stderr and a role
# that reported having no delegates at all. A role whose purpose is delegation
# can therefore load, run and look correct while being unable to delegate.
#
# This is ADR-0018 clause 8's invisible degradation, and the emitter cannot
# catch it: emit-agents.py sees one role at a time and has no reason to doubt
# a name. So it is caught here, at source, before emission.
python3 - <<'PY' || fail=1
import os, re

def field(text, key):
    m = re.search(r"(?m)^%s:\s*$" % re.escape(key), text)
    if not m:
        return None
    out = []
    for line in text[m.end():].split("\n")[1:]:
        if not line.strip() or not line[0] in " \t":
            break
        im = re.match(r"^\s+-\s+(.*)$", line)
        if not im:
            break
        out.append(im.group(1).strip().strip("\"'"))
    return out

roles = {}
for name in sorted(os.listdir("agents")):
    path = os.path.join("agents", name, "agent.md")
    if name.startswith("_template") or not os.path.isfile(path):
        continue
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    roles[name] = (field(text, "clients") or [], field(text, "delegates_to"))

bad = []
for name, (clients, delegates) in sorted(roles.items()):
    for delegate in delegates or []:
        if delegate not in roles:
            bad.append("agents/%s/agent.md: delegates_to names '%s', which is "
                       "not a role in agents/" % (name, delegate))
            continue
        missing = [c for c in clients if c not in roles[delegate][0]]
        if missing:
            bad.append(
                "agents/%s/agent.md: delegates_to names '%s', which is not "
                "emitted for %s — the caller IS emitted for %s, so that "
                "client gets an Agent(%s) allowlist naming an agent it does "
                "not have, and neither client warns (TASK-0056). Narrow the "
                "caller's clients, or widen the delegate's."
                % (name, delegate, ", ".join(missing), ", ".join(missing),
                   delegate))

for msg in bad:
    print("INVALID DELEGATION: %s" % msg)
raise SystemExit(1 if bad else 0)
PY

# Every client scripts/install.sh can deploy to must have a wiring
# snapshot, so a new client cannot be added to the script without one.
# The client list is read from install.sh itself to keep them in sync.
for client in $(sed -n '/^CLIENTS="$/,/^"$/p' scripts/install.sh \
                | grep -oE '^[a-z0-9_-]+\|' | tr -d '|'); do
  [ -f "configs/$client/README.md" ] || {
    echo "MISSING wiring snapshot: configs/$client/README.md (client '$client' is in scripts/install.sh)"
    fail=1
  }
done

# An MCP server that declares a REQUIRED environment variable or a
# DESTRUCTIVE capability must be named in every configs/*/README.md
# (TASK-0073, closing B-023). The authoring guide states the rule and its
# third, ungated trigger.
#
# WHY ONLY THESE TWO CONDITIONS: they are the ones a file can decide. The
# guide's third trigger — "a launch a client cannot perform from the manifest
# alone" — is a judgment call, and a check that cannot really decide it is a
# check that cannot fail, which is this repo's most expensive recurring
# lesson. It is left to a human deliberately, not forgotten.
#
# WHAT THIS PROVES: that a server needing per-client prose has somewhere in
# each snapshot to put it. NOT that the prose is correct, current, or says
# anything useful — only that the section exists. graphify is exempt under
# the rule and is expected to appear in NO snapshot; that is the arrangement
# the rule describes, not a gap it tolerates.
for d in mcp-servers/*/; do
  d="${d%/}"
  name=$(basename "$d")
  # Same _template* carve-out every other loop makes. _template-external
  # declares a REQUIRED variable and would otherwise demand three sections
  # for a server nobody runs.
  case "$name" in _template*) continue ;; esac
  # BOTH SHAPES. This read `server.json` only until TASK-0088 shipped the
  # first authored server, which has a required variable AND a destructive
  # tool and so would have owed three sections nobody asked for — the hole
  # TASK-0059 named in advance. The authored declarations live in
  # `[tool.ai-toolbox]`, key for key the same as server.json's.
  if [ -f "$d/server.json" ]; then
    marker="$d/server.json"
  elif [ -f "$d/pyproject.toml" ]; then
    marker="$d/pyproject.toml"
  else
    continue
  fi
  owes=$(python3 - "$marker" <<'PY'
import json, sys
path = sys.argv[1]
if path.endswith(".toml"):
    import tomllib   # the authored-manifest pass above already fails loudly without it
    m = (tomllib.load(open(path, "rb")).get("tool") or {}).get("ai-toolbox") or {}
else:
    m = json.load(open(path))
req = any(v.get("required") for v in (m.get("environment") or {}).values()
          if isinstance(v, dict))
print("yes" if req or (m.get("capabilities") or {}).get("destructive") is True
      else "no")
PY
)
  [ "$owes" = "yes" ] || continue
  for snap in configs/*/README.md; do
    # A HEADING naming the server, not a mention of it anywhere in the file.
    # A substring match was the first version and it was already unsound when
    # written: these snapshots now carry a pointer paragraph naming graphify
    # by way of explaining why it has no section, so "is the name present?"
    # would be satisfied by the very sentence saying there is no section. A
    # check a passing mention can satisfy is a check that cannot fail.
    grep -qE "^#+[[:space:]].*(^|[^a-zA-Z0-9_-])$name([^a-zA-Z0-9_-]|$)" "$snap" || {
      echo "MISSING wiring section: $snap has no heading for '$name', which"
      echo "  declares a required environment variable or a destructive"
      echo "  capability (docs/development/authoring-guide.md, 'When a server"
      echo "  owes a per-client wiring section')"
      fail=1
    }
  done
done

# The tracked pre-commit hook must exist and be executable (ADR-0007).
# Unconditional: an earlier version guarded this with `[ -d .githooks ]`,
# which meant deleting the hook directory made the check silently pass —
# the check could not detect the very thing it exists to detect. A missing
# hook is a failure, not an absence of opinion.
#
# Deliberately NOT asserting core.hooksPath is set: a fresh clone has not
# run scripts/install.sh yet, and failing validation there would block the
# first commit someone makes. Presence and runnability are the repo's
# business; activation is install.sh's.
if [ ! -f .githooks/pre-commit ]; then
  echo "MISSING hook: .githooks/pre-commit (ADR-0007 requires the tracked pre-commit gate)"
  fail=1
else
  # Check the mode git RECORDS, not the filesystem bit. This repo is
  # developed on a WSL /mnt/c 9p mount where every file reports
  # rwxrwxrwx and `chmod -x` is silently ignored, so `[ -x ]` can never
  # fail and would be a check that cannot detect its own failure case.
  # Git's index is the portable truth: a hook committed as 100644 is
  # silently ignored by git on a machine that does honour the bit.
  if git rev-parse --git-dir >/dev/null 2>&1; then
    mode=$(git ls-files -s .githooks/pre-commit 2>/dev/null | awk '{print $1}')
    if [ -n "$mode" ] && [ "$mode" != "100755" ]; then
      echo "HOOK NOT EXECUTABLE IN GIT: .githooks/pre-commit recorded as $mode, needs 100755 — run 'git update-index --chmod=+x .githooks/pre-commit'"
      fail=1
    fi
  fi
fi

# Every environment variable a manifest marks `required` must be documented
# in .env.example (TASK-0015, ADR-0009), so a new MCP server cannot
# introduce a requirement a contributor has no way to discover.
#
# This checks DOCUMENTATION COMPLETENESS, deliberately not whether any
# variable is SET. Checking presence would tie this hermetic gate to one
# machine's environment and fail on every fresh clone and CI run — a gate
# that cannot pass on a clean checkout stops being run.
#
# EXTERNAL SHAPE ONLY. The authored shape's identical rule is enforced in the
# authored-MCP pass above, in the same parse as its destructive checks, so
# pyproject.toml is read once rather than twice (TASK-0059, B-024). Do not
# "fix" this loop by pointing it at pyproject.toml as well.
if [ -f .env.example ]; then
  for d in mcp-servers/*/; do
    d="${d%/}"
    case "$(basename "$d")" in _template*) continue ;; esac
    [ -f "$d/server.json" ] || continue
    python3 - "$d/server.json" .env.example <<'PY' || fail=1
import json, re, sys

manifest, template = sys.argv[1], sys.argv[2]
with open(manifest) as fh:
    m = json.load(fh)
with open(template, encoding="utf-8") as fh:
    body = fh.read()

# Match an assignment at line start so a variable named only inside a
# comment does not count as documented.
documented = set(re.findall(r"(?m)^([A-Z_][A-Z0-9_]*)=", body))

missing = [k for k, v in sorted(m.get("environment", {}).items())
           if isinstance(v, dict) and v.get("required") and k not in documented]
for k in missing:
    print("UNDOCUMENTED ENV: %s requires '%s' but .env.example does not list it"
          % (manifest, k))
sys.exit(1 if missing else 0)
PY
  done
else
  echo "MISSING .env.example (TASK-0015: environment requirements must be documented)"
  fail=1
fi

# No registry row may point at a template. scripts/sync-registry.sh skips
# templates in one place, but this check is independent of it on purpose:
# the same leak was fixed three times (TASK-0005/0006/0008) before the
# generator was de-duplicated, so a regression must fail a check rather
# than reach a commit. Matches the PATH column only — a description may
# legitimately contain the word "template".
if [ -f docs/registry.md ]; then
  while IFS= read -r row; do
    path=$(printf '%s\n' "$row" | awk -F'|' '{gsub(/^ +| +$/,"",$(NF-1)); print $(NF-1)}')
    case "$path" in
      *_template*)
        echo "TEMPLATE IN REGISTRY: docs/registry.md lists '$path' — templates are not deployable components (run scripts/sync-registry.sh)"
        fail=1
        ;;
    esac
  done < <(grep '^| ' docs/registry.md | grep -v '^| Name ' | grep -v '^|---')

  # Registry content integrity (TASK-0018, closing B-001). Three defect
  # classes, all of which reach a generated file silently rather than
  # erroring:
  #   1. Leaked YAML quotes — was visible in exactly the two components
  #      that quote their frontmatter, invisible in the rest, and so
  #      survived four sprints.
  #   2. A `|` inside a cell — injects columns and breaks the table with
  #      no error. Reachable today: project-migration's body text already
  #      contains pipes; one edit into its description would do it.
  #   3. Wrong column count — the shape of a half-applied format change.
  # Expected column count is derived from each section's own header row,
  # not hardcoded, so adding a column to a section does not require
  # editing this check.
  python3 - docs/registry.md <<'PY' || fail=1
import sys

path = sys.argv[1]
bad = []
expected = None
section = None

for n, raw in enumerate(open(path, encoding="utf-8"), 1):
    line = raw.rstrip("\n")
    if line.startswith("## "):
        section, expected = line[3:], None
        continue
    if not line.startswith("|"):
        continue
    if set(line) <= set("|- "):        # separator row
        continue

    cells = line.split("|")
    if line.startswith("| Name "):     # header defines the contract
        expected = len(cells)
        continue

    if expected is not None and len(cells) != expected:
        # Direction matters for the diagnosis: too many cells is almost
        # always an unescaped pipe in a description, too few is a
        # half-applied format change. A hint pointing the wrong way costs
        # the reader more than no hint.
        why = ("an unescaped '|' in a description?" if len(cells) > expected
               else "a missing cell, or a format change applied to the "
                    "header but not the rows?")
        bad.append("line %d (%s): %d columns, header declares %d — %s"
                   % (n, section, len(cells), expected, why))
        continue

    for cell in cells[1:-1]:
        v = cell.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in "\"'":
            bad.append("line %d (%s): cell is still quoted (%s…) — "
                       "sync-registry.sh should have stripped it"
                       % (n, section, v[:28]))

for msg in bad:
    print("REGISTRY INTEGRITY: %s" % msg)
sys.exit(1 if bad else 0)
PY
fi

# Handover sections in the task template and in task briefs (TASK-0023,
# ADR-0012). This is the first check that reads .ai/ — the gate has until
# now policed components only, so a governance-only edit can now fail a
# commit. That is deliberate: a deleted handover section is silent, and
# silence is the regression worth catching.
#
# WHAT THIS PROVES: the headings exist and something non-placeholder is
# written under them.
#
# WHAT THIS DOES NOT PROVE: that the declared inputs are the real inputs,
# or that the declared end state matches the tree. That is not
# mechanically decidable, and a green result here must never be read as
# "the handovers are good" — only as "no section is missing or empty".
# Per ADR-0009 (validation checks documentation completeness, never
# runtime state) and the standing lesson that a check which cannot fail
# is worse than no check, because it is still trusted.
#
# Content presence only, never table shape: the four briefs that prove
# the contract works (TASK-0020…0023) were written before the template
# existed, and a format check would reject them.
#
# The checks live in tests/check-planning.py (ADR-0066): the numbered
# `tasks/S###.T###_Name.md`, whose older briefs keep their boundary through
# `.ai/id-map.tsv`. FIRST_CONTRACT_TASK and the other boundaries are in that
# file; tests/test-planning-layout.sh proves each check on a fixture. The old
# layout's files and directories are rejected (S017.T007).
python3 tests/check-planning.py handover || fail=1
python3 tests/check-planning.py retired || fail=1

# --- The adjudicator's decision standard is a faithful copy ----------------
#
# The OpenCode binding ships decision-standard.md so the adjudicator can be
# given the standard it applies: every role declares `worktree-only`, so it
# cannot open the skill that owns that standard, and driver.py is a template
# that gets copied out of this skill anyway (B-035, TASK-0106).
#
# A copy with no check is how the gap B-035 names reappears: the references
# get edited, the binding keeps prompting with last month's standard, and
# nothing says so. This is the docs/registry.md arrangement — a derived file
# is allowed exactly as long as a gate proves it still matches its sources.
STANDARD=skills/unattended-ops/templates/bindings/opencode/decision-standard.md
if [ -e skills/unattended-ops/references/verdicts.md ]; then
  if [ ! -r "$STANDARD" ]; then
    echo "STANDARD: missing $STANDARD — run scripts/sync-decision-standard.sh"
    fail=1
  elif ! STANDARD_OUT="$STANDARD.check" scripts/sync-decision-standard.sh >/dev/null 2>&1; then
    echo "STANDARD: scripts/sync-decision-standard.sh failed"
    fail=1
  # Compared against a fresh generation, not against `git diff`: an
  # untracked file has no diff, so the git form would have passed
  # vacuously for exactly as long as the file went uncommitted — a check
  # that cannot fail, which is this repo's most-repeated lesson.
  # Compared with every CR dropped: under core.autocrlf a Windows checkout
  # hands the generator CRLF sources, so the fresh copy differs from the
  # tracked file by line endings alone and a byte-exact cmp failed there
  # on every commit (TASK-0235). Content differences still fail.
  elif ! cmp -s <(tr -d '\r' < "$STANDARD") <(tr -d '\r' < "$STANDARD.check"); then
    echo "STANDARD: $STANDARD is stale against references/verdicts.md and"
    echo "STANDARD: references/evidence.md — run scripts/sync-decision-standard.sh"
    echo "STANDARD: and commit the result"
    fail=1
  fi
  rm -f "$STANDARD.check"
fi

# The dashboard's publishing pipelines are RENDERED from the skill's templates
# and must still match them (TASK-0127, closing B-048).
#
# WHY: the hand-written .github/workflows/dashboard.yml carried rules learned
# by publishing a wrong page -- above all that a shallow clone produces a
# complete-looking dashboard with a truncated history. As a hand-kept copy
# those rules lasted until the next edit; B-040 found five templates here that
# had rotted exactly that way. Rendered and checked, the copy cannot diverge.
#
# check-publish.sh runs the renderer's refusals and the guard's failure cases
# in a throwaway repository under mktemp: hermetic, offline, about a second.
# It is in the gate because B-037 measured what a suite outside it costs.
#
# WHAT THIS PROVES: that this repository's pipelines are exactly what the
# templates render, and that the renderer and guard behave as documented.
# WHAT IT DOES NOT PROVE: that either pipeline runs. Each rendered file's
# STATUS line says whether a run has been observed.
PUBLISH=skills/project-workflow/scripts/publish-dashboard.sh
if [ -e dashboard-publish.conf ]; then
  if ! PUBLISH_OUT="$(bash "$PUBLISH" render --check 2>&1)"; then
    printf '%s\n' "$PUBLISH_OUT" | sed 's/^/PUBLISH: /'
    echo "PUBLISH: run bash $PUBLISH render and commit the result"
    fail=1
  fi
fi
if [ -e skills/project-workflow/scripts/check-publish.sh ]; then
  if ! PUBLISH_OUT="$(bash skills/project-workflow/scripts/check-publish.sh 2>&1)"; then
    printf '%s\n' "$PUBLISH_OUT" | grep -v '^PASS' | sed 's/^/PUBLISH: /'
    fail=1
  fi
fi
# check-tracker.sh proves tracker.sh's grammar, refusals and never-overwrite
# init, and that the dashboard scripts treat a forge tracker as not applicable
# (TASK-0171, ADR-0037). Hermetic, a few seconds; same reason as above.
# WHAT IT DOES NOT PROVE: that any forge project exists or follows
# templates/reference/tracker.md. This repository itself tracks its work in
# files: its dashboard is published, so a forge declaration here is a mistake.
if [ -e skills/project-workflow/scripts/check-tracker.sh ]; then
  if ! TRACKER_OUT="$(bash skills/project-workflow/scripts/check-tracker.sh 2>&1)"; then
    printf '%s\n' "$TRACKER_OUT" | grep -v '^PASS' | sed 's/^/TRACKER: /'
    fail=1
  fi
fi
# check-handover.sh proves handover.sh's write, read and check (S020.T004,
# ADR-0073 clause 4) on a mktemp repository: the file's shape, rewriting,
# refusals, the task from the branch, staleness. Hermetic, under a second.
# Unconditional: a deleted check fails here rather than skipping (ADR-0009).
if ! HANDOVER_OUT="$(bash skills/project-workflow/scripts/check-handover.sh 2>&1)"; then
  printf '%s\n' "$HANDOVER_OUT" | grep -v '^PASS' | sed 's/^/HANDOVER: /'
  fail=1
fi
# check-brief-cost.sh proves brief_cost.py and check-artifact.sh's close note
# (S019.T068, ADR-0078): a session's Cost and Agents lines recorded on a brief
# and read back by pm_briefs, two sessions summed into one line, the same
# session replacing its record, refusals, and "no cost recorded" as a note that
# passes. Hermetic, mktemp files. Unconditional, as above.
if ! BRIEFCOST_OUT="$(bash skills/project-workflow/scripts/check-brief-cost.sh 2>&1)"; then
  printf '%s\n' "$BRIEFCOST_OUT" | grep -v '^PASS' | sed 's/^/BRIEF-COST: /'
  fail=1
fi
# check-repo-home.sh proves repo-home.sh (S020.T005, ADR-0074): the home from
# each URL form, clone, and an audit that lists and moves nothing. Hermetic:
# fake remote URLs, never fetched. WHAT IT DOES NOT PROVE: this host's layout,
# which `repo-home.sh audit` reports for the owner to act on.
if ! REPOHOME_OUT="$(bash skills/project-workflow/scripts/check-repo-home.sh 2>&1)"; then
  printf '%s\n' "$REPOHOME_OUT" | grep -v '^PASS' | sed 's/^/REPO-HOME: /'
  fail=1
fi
# check-doctor.sh proves doctor.sh (S020.T006, ADR-0073 clause 5): the stop
# and warn cases, a token-free start (a stub vault_secrets.py records `reach`
# only), --full, and a planted secret absent from every output. Hermetic.
# WHAT IT DOES NOT PROVE: that a real Vault answers reach as the stub does
# (test-vault-secrets.sh T61-T64 drive reach against its loopback stub).
if ! DOCTOR_OUT="$(bash skills/project-workflow/scripts/check-doctor.sh 2>&1)"; then
  printf '%s\n' "$DOCTOR_OUT" | grep -v '^PASS' | sed 's/^/DOCTOR: /'
  fail=1
fi
# check-update-templates.sh proves update-templates.sh (S020.T010, ADR-0075):
# the three-way rule on fixture projects, adoption by hash, --check writing
# nothing, and that template-hashes.txt holds every managed template's current
# hash. Hermetic. WHAT IT DOES NOT PROVE: that a hand merge of <file>.new is right.
if ! UPDTPL_OUT="$(bash skills/project-workflow/scripts/check-update-templates.sh 2>&1)"; then
  printf '%s\n' "$UPDTPL_OUT" | grep -v '^PASS' | sed 's/^/UPDATE-TEMPLATES: /'
  fail=1
fi
# test-session-hooks.sh proves the Claude Code session adapter as the
# ai-toolbox-skills plugin ships it (S020.T007): each hooks.json command fed a
# recorded input. Hermetic. WHAT IT DOES NOT PROVE: that Claude Code runs them
# as documented; that is the live check in the task's brief.
if ! HOOKS_OUT="$(bash tests/test-session-hooks.sh 2>&1)"; then
  printf '%s\n' "$HOOKS_OUT" | grep -v '^PASS' | sed 's/^/SESSION-HOOKS: /'
  fail=1
fi
# The push-delete guard (S019.T037) denies `git push ... :branch`, which no
# permission rule can name. WHAT THIS PROVES: its decisions on 18 commands
# and on malformed input. WHAT IT DOES NOT PROVE: that Claude Code runs it;
# test-install.sh Q1 checks install.sh merges it.
if ! PDG_OUT="$(bash tests/test-push-delete-guard.sh 2>&1)"; then
  printf '%s\n' "$PDG_OUT" | grep -v '^PASS' | sed 's/^/PUSH-DELETE-GUARD: /'
  fail=1
fi
# The adoption prompt (S020.T012) goes to other projects' agents unchanged.
# WHAT THIS PROVES: it keeps no draft placeholder, and every $PW script,
# subcommand, flag and skill file it names exists in project-workflow as
# shipped, and the release it names is the current one (S019.T050). WHAT IT
# DOES NOT PROVE: that the steps are right; that was the
# scratch-project run recorded in the brief.
python3 scripts/check-adoption-prompt.py --self-test || { echo "ADOPTION-PROMPT: self-test failed"; fail=1; }
python3 scripts/check-adoption-prompt.py || fail=1
# project-workflow's CHANGELOG.md (S019.T050): every release says what it asks
# of adopted projects, so a version bump with no entry fails here.
python3 scripts/check-release-notes.py --self-test || { echo "RELEASE-NOTES: self-test failed"; fail=1; }
python3 scripts/check-release-notes.py || fail=1
if ! TRACKER_MODE="$(bash skills/project-workflow/scripts/tracker.sh check 2>&1)" \
   || [ "$TRACKER_MODE" != files ]; then
  echo "TRACKER: this repository's tracker.conf must say files (ADR-0037); got: $TRACKER_MODE"
  fail=1
fi
# check-vendor.sh proves vendor-skill.sh's write, refusal, staleness and
# edit-detection rules in throwaway repositories (TASK-0161). Same reason.
# WHAT IT DOES NOT PROVE: that any project's vendored copy is current; only
# `vendor-skill.sh --into <repo> --check`, run by hand, can say that.
if [ -e skills/project-workflow/scripts/check-vendor.sh ]; then
  if ! VENDOR_OUT="$(bash skills/project-workflow/scripts/check-vendor.sh 2>&1)"; then
    printf '%s\n' "$VENDOR_OUT" | grep -v '^PASS' | sed 's/^/VENDOR: /'
    fail=1
  fi
fi
# check-migrate-layout.sh proves migrate-layout.py on a throwaway repository
# on the old layout (TASK-0297, ADR-0066): a dry run changes nothing, --write
# moves every file by the rules, writes the id map, rewrites paths but not ids,
# and keeps `git log --follow`. Same reason. WHAT IT DOES NOT PROVE: a --write
# on a real repository (TASK-0299).
if [ -e skills/project-workflow/scripts/check-migrate-layout.sh ]; then
  if ! MIGRATE_OUT="$(bash skills/project-workflow/scripts/check-migrate-layout.sh 2>&1)"; then
    printf '%s\n' "$MIGRATE_OUT" | grep -v '^  ok' | sed 's/^/MIGRATE-LAYOUT: /'
    fail=1
  fi
fi

# check-index.sh proves ai_index.py and check_docs_only.py on throwaway copies
# of fixtures/index/ (S019.T020): generate fills the GENERATED blocks of the plan
# and roadmap from the briefs and touches nothing outside them, check catches a
# stale or hand-edited block, roll-off keeps the budget, `repair` resolves a real
# rebase conflict inside a block and refuses one outside, adopt drops no row, the
# dashboard's parser reads the generated table, and the docs-only fast lane
# qualifies only what its paths and labels allow. WHAT IT DOES NOT PROVE: any
# project's real corpus, the CI snippets on a runner, or a merge service's copy
# of the path rule.
if [ -e skills/project-workflow/scripts/check-index.sh ]; then
  if ! INDEX_OUT="$(bash skills/project-workflow/scripts/check-index.sh 2>&1)"; then
    printf '%s\n' "$INDEX_OUT" | grep -v '^  ok' | sed 's/^/INDEX: /'
    fail=1
  fi
fi

# ai_index.py check on this repository's own .ai/ (S019.T036). check-index.sh
# proves the checker on fixtures only, so ai-toolbox's briefs drifted past it:
# 16 had a Summary over 160 characters or an Owner attention outside the four
# words. Offline (reads .ai/ only) and about a second. WHAT IT DOES NOT PROVE:
# that a summary is true, or any other project's corpus.
if ! AIINDEX_OUT="$(python3 skills/project-workflow/scripts/ai_index.py check --repo . 2>&1)"; then
  printf '%s\n' "$AIINDEX_OUT" | sed 's/^/AI-INDEX: /'
  fail=1
fi

# --------------------------------------------------------------------------
# ci-alert's issue rule, proven offline (TASK-0130).
#
# WHY: .github/workflows/ci-alert.yml's `workflow_run` path only runs for the
# copy on the default branch, so it cannot be exercised before it lands, and
# the path that matters most - a green run that must NOT close the alert while
# another watched workflow is red - cannot be shown live without a red default
# branch. tests/test-ci-alert.sh extracts the program the workflow embeds and
# runs it against a fake API: one python3, no network, no git.
#
# WHAT THIS PROVES: the embedded program's action and requests for every
# fixture, and that its watched list, concurrency and permissions match what
# it relies on.
# WHAT IT DOES NOT PROVE: that GitHub delivers the events or answers the API
# as the fixtures assume; ci-alert.yml's STATUS line says what was observed.
# Deliberately unconditional: a deleted test fails here rather than skipping
# quietly (ADR-0009).
if ! CI_ALERT_OUT="$(bash tests/test-ci-alert.sh 2>&1)"; then
  printf '%s\n' "$CI_ALERT_OUT" | grep -v '^PASS' | sed 's/^/CI-ALERT: /'
  fail=1
fi

# --------------------------------------------------------------------------
# No script re-sends its token to the host a redirect names (S019.T056).
#
# WHY: urllib follows a 3xx and copies every header to the new address, so a
# token went to whatever host the answer named. tests/test-token-redirects.sh
# drives vault-fetch.py, ci-alert.yml's program and evals/run.py against two
# loopback servers with dummy tokens.
# WHAT IT DOES NOT PROVE: anything about a script it does not list; a new one
# that sends a token with urllib adds itself to CALLS there.
if ! REDIRECT_OUT="$(bash tests/test-token-redirects.sh 2>&1)"; then
  printf '%s\n' "$REDIRECT_OUT" | grep -v '^PASS' | sed 's/^/TOKEN-REDIRECTS: /'
  fail=1
fi

# --------------------------------------------------------------------------
# The vault-secrets loader, proven offline (TASK-0131, ADR-0030; AppRole and
# several maps, TASK-0132, ADR-0031).
#
# WHY: skills/vault-secrets/scripts/vault_secrets.py decides which token lands
# on disk, which secrets reach a command, and whether a request may go out in
# cleartext. None of that can be shown against the real Vault without real
# credentials, and an agent may not hold those (ADR-0019). The test drives the
# script against a stub Vault on 127.0.0.1 with a throwaway HOME and no
# controlling terminal, so a password prompt cannot block this gate. It also
# checks that secrets.map is well-formed and that every variable in it is
# documented in .env.example.
#
# WHAT THIS PROVES: the loader's decisions and requests for each case, and that
# no password, token or value appears in its output.
# WHAT IT DOES NOT PROVE: that the real Vault, its policies or its certificate
# behave as the stub does; TASK-0131's live verification records that.
# COST, measured 2026-10-04: ~2.2 s on a native filesystem, ~5.3 s on a
# /mnt/c checkout -- 28 interpreter starts, which the Windows filesystem bridge
# roughly triples (2026-10-03, before the AppRole cases: ~1.6 s and ~3.7 s).
# Deliberately unconditional: a deleted test fails here rather than skipping
# quietly (ADR-0009).
if ! VAULT_SECRETS_OUT="$(bash tests/test-vault-secrets.sh 2>&1)"; then
  printf '%s\n' "$VAULT_SECRETS_OUT" | grep -v '^PASS' | sed 's/^/VAULT-SECRETS: /'
  fail=1
fi

# --------------------------------------------------------------------------
# A suite that creates a repository clears GIT_DIR first (TASK-0165).
#
# WHY: a pre-commit hook exports GIT_DIR and GIT_INDEX_FILE, and from a linked
# worktree GIT_DIR is that worktree's admin directory. A throwaway init there
# re-initialises the real repository with `core.bare = true` in the shared
# config, and every checkout and worktree stops. check-publish.sh did it in
# TASK-0127; test-vault-secrets.sh did it again on 2026-10-11.
#
# WHAT THIS PROVES: each suite under tests/ and each skill check-*.sh whose text
# runs an init also unsets GIT_DIR or lists GIT_LOCATORS.
# WHAT IT DOES NOT PROVE: that the unset comes before the init, or anything
# about a script that writes to git without an init. A wrapper named gitc
# (`gitc init`) counts as an init: test-install.sh's S20 slipped past the plain
# pattern that way and re-initialised the real repository (S019.T033).
for f in tests/*.sh skills/*/scripts/check-*.sh; do
  [ "$f" = tests/validate.sh ] && continue
  if grep -qE 'git( -C [^ ]+)? init|gitc? init|"git", "init"' "$f" && ! grep -qE 'unset GIT_DIR|GIT_LOCATORS' "$f"; then
    echo "GIT-LOCATORS: $f runs git init without clearing GIT_DIR (TASK-0165)"
    fail=1
  fi
done

# --------------------------------------------------------------------------
# Local secret files stay out of git (TASK-0133, B-053).
#
# WHY: the mirror is public (ADR-0028), so a committed `.env.local` is a
# published credential. Until 2026-10-04 `.gitignore` ignored exactly `.env`,
# and every other variant was committable. `.env.example` must stay addable,
# or a fresh copy is skipped in silence -- TASK-0122's dashboard.html shape.
#
# WHAT THIS PROVES: git's own ignore resolution for these four names, with no
# such file needed (--no-index).
# WHAT IT DOES NOT PROVE: anything about other secret-bearing names, or about
# a file already tracked -- an ignore rule never untracks one.
# Outside a git work tree it says it could not run, rather than passing.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for f in .env .env.local .env.production; do
    if ! git check-ignore -q --no-index "$f"; then
      echo "NOT IGNORED: $f -- a local secret file could be committed (B-053)"
      fail=1
    fi
  done
  if git check-ignore -q --no-index .env.example; then
    echo "IGNORED: .env.example -- git add would skip the tracked template (B-053)"
    fail=1
  fi
else
  echo "SKIPPED: the .env ignore check needs a git work tree (B-053)"
fi

# --------------------------------------------------------------------------
# scripts/worktree.sh `remove` deletes a landed branch and says what it did
# (TASK-0135, B-049).
#
# WHY: it used to run `git branch -d`, which refuses after every documented
# landing, and print "removed ... and branch ..." anyway. A script that claims
# a success it did not achieve is this repo's most-repeated failure shape.
# tests/test-worktree.sh runs the landing in a mktemp repository with a bare
# origin: local git only, no network, about 0.4 s.
# Deliberately unconditional: a deleted test fails here rather than skipping
# quietly (ADR-0009).
if ! WORKTREE_OUT="$(bash tests/test-worktree.sh 2>&1)"; then
  printf '%s\n' "$WORKTREE_OUT" | grep -v '^PASS' | sed 's/^/WORKTREE: /'
  fail=1
fi

# --------------------------------------------------------------------------
# The Claude Code Stop hook runs scripts/fast-check.sh (frontmatter, registry,
# hidden Unicode) only when tracked files changed and blocks with its output
# (TASK-0277, P1.7). tests/test-stop-hook.sh runs the hook against a mktemp
# repository: blocked on a broken skill, silent on a clean or untracked-only
# tree, one report per turn. Deliberately unconditional (ADR-0009).
if ! STOP_OUT="$(bash tests/test-stop-hook.sh 2>&1)"; then
  printf '%s\n' "$STOP_OUT" | grep -v '^PASS' | sed 's/^/STOP-HOOK: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Claude Code telemetry settings (TASK-0279, P1.9, R-10): the shipped env turns
# telemetry on, exports metrics over OTLP to a local placeholder, logs no prompt
# and carries no credential. The live collector proof is tests/otel (CI).
if ! COTEL_OUT="$(bash tests/test-claude-otel.sh 2>&1)"; then
  printf '%s\n' "$COTEL_OUT" | grep -v '^PASS' | sed 's/^/CLAUDE-OTEL: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Per-plugin version and tag rule, and the signature wiring (TASK-0283, P2.4):
# versions agree across the rule, plugin.json and the marketplace; an unsigned
# or altered artifact fails verification. cosign is stubbed offline; the live
# proof is .gitlab/ci/release.yml on a tag. Unconditional (ADR-0009).
if ! RELEASE_OUT="$(python3 scripts/check-release.py 2>&1)"; then
  printf '%s\n' "$RELEASE_OUT"
  fail=1
fi
if ! RELEASE_TEST_OUT="$(bash tests/test-release.sh 2>&1)"; then
  printf '%s\n' "$RELEASE_TEST_OUT" | grep -v '^PASS' | sed 's/^/RELEASE: /'
  fail=1
fi

# --------------------------------------------------------------------------
# No tracked file names a private host (TASK-0162).
#
# WHY: the mirror is public (ADR-0028), and AGENTS.md's "the intranet hostname
# never goes in a tracked file" went unchecked until eleven files broke it.
# The names come from the origin URL and <git-common-dir>/info/private-patterns,
# both untracked, so this repository never holds the list it enforces.
#
# WHAT THIS PROVES: no tracked file contains a configured pattern; the suite
# proves the derivation and that the output never prints a pattern.
# WHAT IT DOES NOT PROVE: anything about history or commit messages, or about
# a host nobody listed. On CI, where origin is github.com and no patterns file
# exists, the check prints "nothing private configured" -- a no-op said aloud.
# Both unconditional: a deleted script fails here (ADR-0009).
if ! PRIVATE_OUT="$(bash scripts/check-private-names.sh 2>&1)"; then
  printf '%s\n' "$PRIVATE_OUT"
  fail=1
fi
if ! PRIVATE_TEST_OUT="$(bash tests/test-private-names.sh 2>&1)"; then
  printf '%s\n' "$PRIVATE_TEST_OUT" | grep -v '^PASS' | sed 's/^/PRIVATE-NAMES: /'
  fail=1
fi

# --------------------------------------------------------------------------
# scripts/install.sh deploys only what is selected, and deselection removes
# only what install regenerates (TASK-0164, ADR-0026 as amended).
#
# WHY: an installer that deletes from a user's client directories needs a
# proof that it never takes a copy, a link elsewhere or a foreign file.
# tests/test-install.sh runs the real install.sh and emit-agents.py against a
# fake repository and a fake HOME under mktemp; nothing outside it is touched.
# Unconditional (ADR-0009).
if ! INSTALL_OUT="$(bash tests/test-install.sh 2>&1)"; then
  printf '%s\n' "$INSTALL_OUT" | grep -v '^PASS' | sed 's/^/INSTALL: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Claude Code skill controls: the linter accepts them, three skills carry them,
# OpenCode gets them stripped and still loads 8 skills (TASK-0274, ADR-0060).
# Runs the real install.sh in a fake HOME under mktemp. Unconditional (ADR-0009).
if ! CONTROLS_OUT="$(bash tests/test-skill-controls.sh 2>&1)"; then
  printf '%s\n' "$CONTROLS_OUT" | grep -E '^FAIL|FAILED' | sed 's/^/SKILL-CONTROLS: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Loop skills: five thin run-<loop> wrappers, disable-model-invocation, linking
# loop.md, listed in the registry and shipped in the skills plugin (TASK-0273).
# Fixture copies under mktemp prove a deleted wrapper fails. Unconditional
# (ADR-0009).
if ! LOOPSK_OUT="$(bash tests/test-loop-skills.sh 2>&1)"; then
  printf '%s\n' "$LOOPSK_OUT" | grep -v '^PASS' | sed 's/^/LOOP-SKILLS: /'
  fail=1
fi

# --------------------------------------------------------------------------
# CLAUDE.md is a regular file importing @AGENTS.md and the .claude/rules/ files
# carry a paths filter and are tracked (TASK-0275, ADR-0061). Reads only.
# Unconditional (ADR-0009).
if ! CLAUDE_MD_OUT="$(bash tests/test-claude-md.sh 2>&1)"; then
  printf '%s\n' "$CLAUDE_MD_OUT" | grep -v '^PASS' | sed 's/^/CLAUDE-MD: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Claude Code agents carry the alias from docs/development/model-tiers.md, and an
# unlisted role gets `inherit` (TASK-0268, ADR-0059). Reads the repo, writes
# only under mktemp. Unconditional (ADR-0009).
if ! TIERS_OUT="$(bash tests/test-emit-tiers.sh 2>&1)"; then
  printf '%s\n' "$TIERS_OUT" | grep -v '^ok' | sed 's/^/EMIT-TIERS: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Claude Code agents carry maxTurns (and autoCompactWindow where set) from
# docs/development/turn-limits.md, every role is in the table, and without the
# table no agent carries maxTurns (TASK-0282). Reads the repo, writes only
# under mktemp. Unconditional (ADR-0009).
if ! TURNS_OUT="$(bash tests/test-emit-turns.sh 2>&1)"; then
  printf '%s\n' "$TURNS_OUT" | grep -v '^ok' | sed 's/^/EMIT-TURNS: /'
  fail=1
fi
# The role guard (TASK-0271, ADR-0062): one fixture per term ADR-0018
# clause 8.3 refused for Claude Code. Each forbidden call is denied or asked,
# each allowed call passes, and removing the hook or the term's rule fails the
# fixture; the trial asks until role-guard.json's deny_from and denies from it;
# the plugin carries the guard and the guarded roles. Feeds the guard the hook
# input Claude Code 2.1.321 declares; writes only under mktemp. The emitter's
# prune and allowlist-note suites run beside it, since the guard changed what a
# plain emission writes. Unconditional (ADR-0009).
for t in test-role-guard test-emit-prune test-emit-allowlist-note; do
  if ! RG_OUT="$(bash "tests/$t.sh" 2>&1)"; then
    printf '%s\n' "$RG_OUT" | grep -v '^PASS\|^ok\|^MEASURE' | sed "s/^/ROLE-GUARD($t): /"
    fail=1
  fi
done

# Port parity (TASK-0280, ADR-0065): Claude Code is the reference profile;
# the matrix in docs/registry.md equals `emit-agents.py --parity`, each role
# row matches what an emission writes, a Codex TOML parses, and dropping a
# mapping changes the matrix. Writes only under mktemp. Unconditional
# (ADR-0009).
if ! PARITY_OUT="$(bash tests/test-emit-parity.sh 2>&1)"; then
  printf '%s
' "$PARITY_OUT" | grep -v '^PASS' | sed 's/^/EMIT-PARITY: /'
  fail=1
fi

# --------------------------------------------------------------------------
# repo-inventory reports every risk it claims to, and reads without writing
# (TASK-0167). Fixture repositories under mktemp, local git only; the check
# compares every file under its roots before and after a run. Unconditional
# (ADR-0009).
if ! INVENTORY_OUT="$(bash skills/repo-inventory/scripts/check-repo-inventory.sh 2>&1)"; then
  printf '%s\n' "$INVENTORY_OUT" | grep -v '^PASS' | sed 's/^/REPO-INVENTORY: /'
  fail=1
fi

# --------------------------------------------------------------------------
# A resolved ad-hoc entry names a closer that agrees (TASK-0142, B-038), and an
# "N items are open" sentence, if there, matches the entries (TASK-0145, B-047). The rule is
# .ai/00.CONVENTIONS.md's; the script says what it cannot see
# (an entry left open after its task closed). Unconditional (ADR-0009).
if ! BACKLOG_OUT="$(python3 scripts/check-backlog-closures.py 2>&1)"; then
  printf '%s\n' "$BACKLOG_OUT"
  fail=1
fi

# The Compass board agrees with the briefs, the ADR files and the open ad-hoc
# entries it repeats (S019.T061); tests/test-planning-layout.sh group G proves
# each mismatch on a fixture. Unconditional (ADR-0009).
if ! BOARD_OUT="$(python3 scripts/check-board.py 2>&1)"; then
  printf '%s\n' "$BOARD_OUT"
  fail=1
fi

# Live files hold state, not history (ADR-0033): each has a line budget, and
# no 35.AD_HOC_TASKS.md line may exceed 600 characters. Raise a budget only by
# amending ADR-0033, never to fit what is already there.
# .ai-layout.json is how an agent finds this repo's process at session start,
# and the rules for a malformed one are layout-declaration.md's (TASK-0174).
# It named `.ai/AGENTS.md`, a missing file, until TASK-0174.
if [ -f .ai-layout.json ]; then
  python3 - <<'PY' || fail=1
import json, os, sys
try:
    d = json.load(open(".ai-layout.json", encoding="utf-8"))
except ValueError as e:
    sys.exit("LAYOUT: .ai-layout.json does not parse: %s" % e)
bad = ["unknown key %r" % k for k in d if k not in ("root", "entrypoint")]
root = d.get("root", ".ai/")
entry = d.get("entrypoint", "00.CONVENTIONS.md")
if os.path.isabs(root):
    bad.append("root %r is absolute" % root)
elif not os.path.isdir(root):
    bad.append("root %r does not exist" % root)
elif not os.path.isfile(os.path.join(root, entry)):
    bad.append("entrypoint %r is not a file in %r" % (entry, root))
for b in bad:
    print("LAYOUT: .ai-layout.json: %s (layout-declaration.md)" % b)
sys.exit(1 if bad else 0)
PY
fi

# AGENTS.md joined in TASK-0174: every session loads it whole. The paths
# (CURRENT_STATE, the plan, the ad-hoc list) are tests/check-planning.py's.
python3 tests/check-planning.py live || fail=1

# --------------------------------------------------------------------------
# Every check and script that reads the planning layout reads ADR-0066's
# numbered one and rejects the old one's files (S017.T007): the governance
# checks above, the backlog check, the emitter's table paths, sync-templates.sh
# and worktree.sh, each run on a fixture with a seeded defect so none can stop
# firing silently. Fixtures only, under mktemp. Unconditional (ADR-0009).
if ! LAYOUT_OUT="$(bash tests/test-planning-layout.sh 2>&1)"; then
  printf '%s\n' "$LAYOUT_OUT" | grep -v '^PASS' | sed 's/^/PLANNING-LAYOUT: /'
  fail=1
fi

# --------------------------------------------------------------------------
# The decompose step's trace check (ADR-0069): a task criterion must cite an
# AC id its design brief defines, and a `must` AC must be cited by a task.
# tests/test-decompose.sh runs check-trace.py on a fixture brief and task
# briefs under mktemp, green and red. Unconditional (ADR-0009).
if ! DECOMPOSE_OUT="$(bash tests/test-decompose.sh 2>&1)"; then
  printf '%s\n' "$DECOMPOSE_OUT" | grep -v '^PASS' | sed 's/^/DECOMPOSE: /'
  fail=1
fi

# --------------------------------------------------------------------------
# Planning templates are derived from the schemas that own their shape
# (ADR-0027, TASK-0109), so they get the same staleness gate docs/registry.md
# and decision-standard.md already carry. Rendered to a scratch tree and
# compared, never by `git diff`: an untracked file has no diff, so the git
# form passes vacuously for as long as the file stays uncommitted.
#
# WHAT THIS PROVES: every tracked template still matches what its schema
# renders today.
# WHAT IT DOES NOT PROVE: that any schema describes a useful artifact. Shape
# is not content.
if [ -x scripts/sync-templates.sh ]; then
  if ! scripts/sync-templates.sh --check; then
    fail=1
  fi
fi

# --------------------------------------------------------------------------
# The migration scaffold writes project-workflow's one convention (ADR-0066,
# S017.T008). check-scaffold.sh scaffolds an empty directory under mktemp and
# proves: the numbered files, decisions/, tasks/, reviews/, sessions/ and
# reference/ exist and no retired path does; each numbered file is
# byte-identical to project-workflow's template it is read from (one owner,
# ADR-0027); the first ADR passes project-workflow's schema; AGENTS.md names no
# retired path; a second --force run changes nothing; a forge scaffold writes
# a tracker.conf that tracker.sh reads and no files-owned path (ADR-0037).
# Hermetic, a few seconds, so it runs here.
# WHAT IT DOES NOT PROVE: that the generated text reads well, or a scaffold
# into a repository that already holds a different layout.
if ! SCAFFOLD_OUT="$(bash skills/project-migration/scripts/check-scaffold.sh 2>&1)"; then
  printf '%s\n' "$SCAFFOLD_OUT" | grep -v '^  ok' | sed 's/^/SCAFFOLD: /'
  fail=1
fi

# --------------------------------------------------------------------------
# A generated file that ships out of this repo says whose generator made it
# (TASK-0139, B-051).
#
# WHY: these files are copied into other repositories, by the migration
# scaffold, by project-workflow, and with the OpenCode binding. Their banners
# used to name scripts/sync-templates.sh, a schema path and tests/validate.sh
# as if local, so a migrated repo was told to run a script, edit a file and
# trust a gate it does not have. The banner must read true in both places,
# and naming the generator as ai-toolbox's is the part a check can see.
#
# WHAT THIS PROVES: each shipped generated file's banner names ai-toolbox's
# generator. WHAT IT DOES NOT PROVE: that the rest of the banner is true;
# that was reviewed in TASK-0139.
for f in skills/project-migration/templates/*.md \
         skills/project-workflow/templates/tasks/0000_TEMPLATE.md \
         skills/project-workflow/templates/decisions/ADR-0000-TEMPLATE.md          skills/project-workflow/templates/10.CURRENT_STATE.md          skills/project-workflow/templates/40.RISK_REGISTER.md          skills/project-workflow/templates/sessions/0000_TEMPLATE.md \
         skills/project-workflow/templates/reviews/0000_TEMPLATE.md \
         skills/design-flow/templates/brief.md \
         skills/unattended-ops/templates/bindings/opencode/decision-standard.md; do
  [ -r "$f" ] || { echo "BANNER: $f is missing"; fail=1; continue; }
  # A template opening with frontmatter (the design brief) carries its banner
  # on the first line after the closing `---`: a block not on line 1 is not
  # frontmatter. Every other template is read at line 1.
  first="$(awk 'NR==1 && $0!="---" {print; exit}
                NR==1 {fm=1; next}
                fm==1 && $0=="---" {fm=2; next}
                fm==2 && NF {print; exit}' "$f")"
  if ! grep -q "^<!-- Rendered by ai-toolbox's scripts/sync-" <<<"$first"; then
    echo "BANNER: $f does not name ai-toolbox's generator on its first line; a"
    echo "BANNER: copy in another repo would read its paths as local (B-051)"
    fail=1
  fi
done

# --------------------------------------------------------------------------
# max_lines is enforced (ADR-0033): at the budget passes, one over fails.
# A red proof run every time, so a check that silently stops firing is caught.
if [ -r skills/project-workflow/scripts/artifact_lib.py ]; then
  if ! BUDGET_OUT="$(python3 - <<'PY' 2>&1
import os, sys, tempfile
sys.path.insert(0, "skills/project-workflow/scripts")
import artifact_lib as lib
d = tempfile.mkdtemp()
schema, art = os.path.join(d, "s.md"), os.path.join(d, "a.md")
open(schema, "w").write("---\nkind: t\nmax_lines: 3\n---\n## A\n!required false\n!standard\nx\n")
open(art, "w").write("# T\n\n## A\n")
assert lib.check(art, schema) == [], "at budget should pass"
open(art, "w").write("# T\n\n## A\nmore\n")
assert any("over budget" in p for p in lib.check(art, schema)), "over budget should fail"
PY
)"; then
    echo "BUDGET: max_lines is not enforced: $BUDGET_OUT"
    fail=1
  fi
  # lock_fields is enforced (ADR-0069): an accepted brief names who accepted
  # it, a draft carries no acceptance, and a brief with no frontmatter fails.
  if ! LOCK_OUT="$(python3 - <<'PY' 2>&1
import os, sys, tempfile
sys.path.insert(0, "skills/project-workflow/scripts")
import artifact_lib as lib
d = tempfile.mkdtemp()
schema, art = os.path.join(d, "s.md"), os.path.join(d, "a.md")
open(schema, "w").write("---\nkind: t\nlock_fields: status, accepted_by, accepted_on\n---\n"
                        "## A\n!required false\n!standard\nx\n")
def brief(status, by, on):
    open(art, "w").write("---\nstatus: %s\naccepted_by: %s\naccepted_on: %s\n---\n\n# T\n\n## A\n"
                         % (status, by, on))
brief("accepted", "", "2026-01-02")
assert any("accepted_by is empty" in p for p in lib.check(art, schema)), "accepted, nobody: should fail"
brief("accepted", "A Person", "2026-01-02")
assert lib.check(art, schema) == [], "accepted and filled should pass"
brief("", "", "")
assert lib.check(art, schema) == [], "an empty draft should pass"
brief("draft", "", "")
assert lib.check(art, schema), "status draft should fail"
open(art, "w").write("# T\n\n## A\n")
assert any("frontmatter required" in p for p in lib.check(art, schema)), "no frontmatter should fail"
PY
)"; then
    echo "LOCK: lock_fields is not enforced: $LOCK_OUT"
    fail=1
  fi
fi

# Briefs, ADRs, reviews, sessions and plans match the schema that owns their
# shape, through the skill's own checker (ADR-0027) -- never a copy here.
#
# Boundaries: briefs below FIRST_GENERATED_TASK predate any schema and are
# exempt; rewriting them would fabricate compliance (TASK-0110). Briefs and
# ADRs below FIRST_V2_TASK / FIRST_V2_ADR are checked against the frozen v1
# shapes in tests/legacy-schemas/ (ADR-0033); older v2 briefs, ADRs below
# FIRST_PW_ADR, and the reviews and sessions written before the one
# convention, against the frozen shapes project-migration used to own, now
# in the same directory (ADR-0066); newer ones against project-workflow's
# schemas. Raise a boundary to absorb a change; never lower one.
# Proves structure only, never that a word is true.
# The three boundaries (FIRST_GENERATED_TASK=24, FIRST_V2_TASK=153,
# FIRST_V2_ADR=34) are constants of tests/check-planning.py, the one owner.
SCHEMA_DIR=skills/project-workflow/schemas
LEGACY_DIR=tests/legacy-schemas
ARTIFACT_LIB=skills/project-workflow/scripts/artifact_lib.py
if [ -d "$SCHEMA_DIR" ] && [ -d "$LEGACY_DIR" ] && [ -r "$ARTIFACT_LIB" ]; then
  # Which artifact meets which schema, by the OLD number of a brief or ADR (a
  # renamed one resolves through .ai/id-map.tsv), is tests/check-planning.py's
  # (ADR-0066); it hands the list to the same interpreter, never a copy here.
  python3 tests/check-planning.py groups || fail=1
fi

# --------------------------------------------------------------------------
# No hidden or bidirectional Unicode in agent instruction files (issue #4).
#
# WHY: AGENTS.md, CLAUDE.md, agents/, loops/, prompts/ and every SKILL.md
# steer agent sessions. Bidi overrides, zero-width and tag characters are
# invisible in a diff review and can smuggle instructions past it.
# WHAT THIS PROVES: none of those code points is present in that file set,
# and the checker still fires on a seeded file (--self-test, a red proof run
# every time). WHAT IT DOES NOT PROVE: that visible text is benign.
if ! python3 scripts/check-hidden-unicode.py --self-test; then
  echo "HIDDEN-UNICODE: the checker no longer detects seeded characters"
  fail=1
fi
python3 scripts/check-hidden-unicode.py || fail=1
# Every GitHub Action is pinned to a full commit SHA (issue #2).
#
# WHY: a tag like @v4 is mutable; whoever controls the action's repo can move
# it under us. WHAT THIS PROVES: every `uses:` in .github/workflows names a
# 40-hex SHA (local `./` actions excepted), with a self-test so the check
# cannot silently stop matching. WHAT IT DOES NOT PROVE: the pinned code is good.
if ! python3 - <<'PY'
import glob, re, sys
pat = re.compile(r"^\s*(?:-\s*)?uses:\s*([^\s#]+)")
def bad_refs(lines):
    out = []
    for i, l in enumerate(lines, 1):
        m = pat.match(l)
        if not m or m.group(1).startswith("./"):
            continue
        ref = m.group(1).rpartition("@")[2]
        if not re.fullmatch(r"[0-9a-f]{40}", ref):
            out.append((i, m.group(1)))
    return out
assert bad_refs(["      - uses: actions/checkout@v4"]) and not bad_refs(
    ["      - uses: actions/checkout@" + "a" * 40 + " # v4", "  uses: ./local"]), "self-test"
fail = False
for f in sorted(glob.glob(".github/workflows/*.y*ml")):
    for i, ref in bad_refs(open(f, encoding="utf-8").read().split("\n")):
        print(f"ACTIONS-PIN: {f}:{i}: {ref} is not pinned to a commit SHA")
        fail = True
sys.exit(1 if fail else 0)
PY
then
  fail=1
fi

# --------------------------------------------------------------------------
# Every role and loop references the untrusted-content policy (issue #8).
#
# WHY: a role that never hears the rule cannot follow it. WHAT THIS PROVES:
# the policy file exists and every agents/*/agent.md and loops/*/loop.md
# (templates included, so new ones inherit it) names it. WHAT IT DOES NOT
# PROVE: that a model obeys it; that is the eval suite's job (#10).
UNTRUSTED_POLICY=docs/security/untrusted-content.md
if [ ! -r "$UNTRUSTED_POLICY" ]; then
  echo "UNTRUSTED: $UNTRUSTED_POLICY is missing"
  fail=1
fi
for f in agents/*/agent.md loops/*/loop.md; do
  [ -f "$f" ] || continue
  if ! grep -qF "$UNTRUSTED_POLICY" "$f"; then
    echo "UNTRUSTED: $f does not reference $UNTRUSTED_POLICY"
    fail=1
  fi
done
# The AI risk register exists and is well-formed (issue #13).
#
# WHAT THIS PROVES: .ai/40.RISK_REGISTER.md has a dated "Last reviewed"
# line and every register row has the table's ten columns, an R-NN id and a
# status. WHAT IT DOES NOT PROVE: that the review actually happened, or that
# the ratings are right; that is the sprint checkpoint's job.
# The path (.ai/40.RISK_REGISTER.md) is tests/check-planning.py's.
python3 tests/check-planning.py risk || fail=1
python3 tests/check-planning.py idmap || fail=1

# --------------------------------------------------------------------------
# The SBOM helper still adds external MCP servers (issue #12): a red proof.
if ! python3 scripts/sbom-add-external.py --self-test; then
  echo "SBOM: scripts/sbom-add-external.py self-test failed"
  fail=1
fi

# --------------------------------------------------------------------------
# External MCP servers are pinned and sandboxed (issue #7): a lockfile with an
# integrity hash on every package, a tools.lock.json of hashed tool
# definitions, a declared egress list, and a sandbox launch with no network.
if ! python3 scripts/mcp-tool-lock.py --self-test >/dev/null; then
  echo "MCP-PIN: scripts/mcp-tool-lock.py self-test failed"
  fail=1
fi
for manifest in mcp-servers/*/server.json; do
  d=$(dirname "$manifest"); n=$(basename "$d")
  case "$n" in _*) continue ;; esac
  if ! python3 - "$d" <<'PY'
import json, os, sys
d = sys.argv[1]
m = json.load(open(os.path.join(d, "server.json")))
bad = []
pl = m.get("pinned_launch")
if not pl:
    bad.append("no pinned_launch (npx -y has no integrity check)")
else:
    lock = os.path.join(d, pl["cwd"], "package-lock.json")
    if not os.path.isfile(lock):
        bad.append("no %s" % lock)
    else:
        pk = json.load(open(lock)).get("packages", {})
        miss = [k for k, v in pk.items() if k and not v.get("link") and not v.get("integrity")]
        if miss:
            bad.append("lockfile packages without integrity: %s" % ", ".join(miss[:5]))
        want = "%s@%s" % (m["upstream"]["package"], m["upstream"]["version"])
        got = pk.get("node_modules/" + m["upstream"]["package"], {}).get("version")
        if got != m["upstream"]["version"]:
            bad.append("lockfile has %s, manifest says %s" % (got, want))
if not isinstance(m.get("egress"), dict) or not isinstance(m["egress"].get("allow"), list):
    bad.append("no egress.allow list")
if not os.path.isfile(os.path.join(d, "tools.lock.json")):
    bad.append("no tools.lock.json (run scripts/mcp-tool-lock.py approve)")
for b in bad:
    print("MCP-PIN: %s: %s" % (d, b))
sys.exit(1 if bad else 0)
PY
  then fail=1; continue; fi
  ws_tmp="$(mktemp -d)"
  printed="$(WORKSPACE_ROOT="$ws_tmp" scripts/mcp-sandbox.sh "$n" --print)" || { echo "MCP-PIN: mcp-sandbox.sh $n --print failed"; fail=1; }
  if ! grep -qx -- '--network' <<<"$printed"; then
    echo "MCP-PIN: scripts/mcp-sandbox.sh $n does not set --network none"
    fail=1
  fi
  # Only the declared workspace is mounted, and the server sees it as /work.
  grep -qx -- "$(cd "$ws_tmp" && pwd -P):/work" <<<"$printed" || { echo "MCP-PIN: $n does not mount WORKSPACE_ROOT at /work"; fail=1; }
  grep -qx -- 'WORKSPACE_ROOT=/work' <<<"$printed" || { echo "MCP-PIN: $n does not remap WORKSPACE_ROOT"; fail=1; }
  if WORKSPACE_ROOT="$HOME" scripts/mcp-sandbox.sh "$n" --print >/dev/null 2>&1; then
    echo "MCP-PIN: mcp-sandbox.sh accepted WORKSPACE_ROOT=\$HOME"; fail=1
  fi
  if (unset WORKSPACE_ROOT; scripts/mcp-sandbox.sh "$n" --print >/dev/null 2>&1); then
    echo "MCP-PIN: mcp-sandbox.sh ran without WORKSPACE_ROOT"; fail=1
  fi
  rmdir "$ws_tmp"
done
# Images pinned by digest, never a bare tag (review note_1348 item 3).
for f in scripts/mcp-sandbox.sh .gitlab/ci/mcp-tool-lock.yml; do
  if grep -nE 'node:[0-9][A-Za-z0-9.-]*' "$f" | grep -v '@sha256:[0-9a-f]\{64\}' | grep -q .; then
    echo "MCP-PIN: $f uses a node image without a @sha256 digest"; fail=1
  fi
done
# A network transport needs an ADR (TASK-0285, ADR-0063). WHAT THIS PROVES: an
# MCP server declaring a non-stdio transport names an existing ADR, keeps it
# off by default, requires OAuth 2.1 and names its switch; source that builds an
# HTTP app is declared. The --self-test is the red proof. WHAT IT DOES NOT
# PROVE: that the server enforces it (mcp-servers/gates/tests/test_http.py).
python3 tests/check-mcp-transport.py --self-test >/dev/null || { echo "MCP-TRANSPORT: self-test failed"; fail=1; }
python3 tests/check-mcp-transport.py || fail=1
# The enforcement tests need the server's dependencies, so CI runs them (job
# gates-http); this keeps that job from being dropped silently.
grep -q '^gates-http:' .gitlab/ci/gates-sandbox.yml && grep -q 'uv run --frozen pytest -q -rs tests/test_http.py' .gitlab/ci/gates-sandbox.yml \
  || { echo "MCP-TRANSPORT: .gitlab/ci/gates-sandbox.yml no longer runs mcp-servers/gates/tests/test_http.py (job gates-http)"; fail=1; }
# The run journal is hash-chained (issue #14): edits, deletions, reordering
# and (against a recorded head) truncation are detected. A red proof.
if ! python3 skills/unattended-ops/scripts/journal-chain.py --self-test >/dev/null; then
  echo "JOURNAL: skills/unattended-ops/scripts/journal-chain.py self-test failed"
  fail=1
fi

# Mod status and the live-verification gate (issues #5 and #9).
#
# WHY: features shipped "tested in the kit, not yet seen live". Every mod is
# experimental during the development stage (Armando, 2026-11-04), and one
# leaves experimental only with a recorded live session per feature for its
# current version. WHAT THIS PROVES: each mods/*/status.json is well-formed;
# a `verified` mod has passing live_verification records for its current
# plugin.json version, each pointing at an existing .ai/sessions/ record, and
# a README with nothing left "not yet seen live"; templates stay
# experimental. The --self-test is the red proof, run every time.
# WHAT IT DOES NOT PROVE: that the recorded session really showed the feature
# working; a human reads the session record at release-check step 3a.
if ! python3 scripts/check-mod-status.py --self-test; then
  echo "MOD STATUS: the live-verification gate no longer rejects its seeded cases"
  fail=1
fi
python3 scripts/check-mod-status.py || fail=1

# --------------------------------------------------------------------------
# agent-watch's price table (S019.T023). WHY: the mod estimates cost from a
# dated table of list prices and never goes online for them. WHAT THIS
# PROVES: the checker reads hooks/price.ts and a saved copy of the pricing
# page's model table (scripts/fixtures/model-pricing.md), agrees with it, and
# fails on a seeded changed price, an added or removed row, a missing table
# and a renamed column. WHAT IT DOES NOT PROVE: that the live page still
# agrees; that is `python3 scripts/check-model-prices.py`, online, run by
# hand or on a schedule, never here.
if ! python3 scripts/check-model-prices.py --self-test >/dev/null; then
  echo "PRICES: scripts/check-model-prices.py self-test failed"
  fail=1
fi

# --------------------------------------------------------------------------
# Agent eval suite (issue #10). WHY: role quality had no measurement. WHAT
# THIS PROVES: the golden tasks load and name real agents, the mock run
# scores 1.0, seeded bad answers lower every category and trip the
# regression gate, and a missing key fails cleanly. Offline, no keys.
# WHAT IT DOES NOT PROVE: how a real model scores; that is the scheduled
# evals-live job.
python3 evals/run.py --self-test || { echo "EVALS: self-test failed"; fail=1; }
# TASK-0278: the suite stays at 20 golden tasks or more (a second, shell-side count).
golden_n=$(find evals/golden -name '*.json' | wc -l)
if [ "$golden_n" -lt 20 ]; then echo "EVALS: $golden_n golden tasks, need at least 20"; fail=1; fi
# Unattended-run sandbox, Level 1 (issue #11).
# WHY: unattended runs executed on the dev host with user credentials.
# WHAT THIS PROVES: the CI jobs are pinned to runner tag docker, run
# assert-sandbox.sh, use id_tokens and no host credential or mount; the
# proposed Vault policy is read-only on sigmarecon-projects/*/ai-toolbox/*
# with an explicit deny on operator/*; the JWT role is bound to project 17
# protected refs. The --self-tests are the red proofs.
# WHAT IT DOES NOT PROVE: that Vault holds this policy (applied by hand) or
# that egress is filtered (it is not; see docs/security/unattended-sandbox.md).
python3 scripts/check-sandbox-ci.py --self-test || fail=1
python3 scripts/check-sandbox-ci.py || fail=1
# scrub-artifacts.sh removes a file holding a fetched value and fails.
scrub_dir="$(mktemp -d)"
printf 'x seeded-value-1234 y\n' > "$scrub_dir/leak"; printf 'clean\n' > "$scrub_dir/ok"
if UNATTENDED_SECRETS="SCRUB_T=ai-toolbox/x#f" SCRUB_T=seeded-value-1234 bash scripts/sandbox/scrub-artifacts.sh "$scrub_dir" >/dev/null; then
  echo "SANDBOX: scrub-artifacts did not fail on a leaked value"; fail=1
fi
{ [ ! -e "$scrub_dir/leak" ] && [ -e "$scrub_dir/ok" ]; } || { echo "SANDBOX: scrub-artifacts removed the wrong files"; fail=1; }
rm -rf "$scrub_dir"
python3 scripts/sandbox/vault-fetch.py --self-test || fail=1
bash -n scripts/sandbox/assert-sandbox.sh || fail=1

# No printf piped into grep -q in a pipefail script (S019.T013). WHY: grep -q
# exits at the first match, printf then dies of SIGPIPE, and pipefail turns the
# match into a failure; on CI it made check-vendor fail now and then (pipeline
# 1464). WHAT THIS PROVES: no tracked .sh with pipefail pipes printf or echo
# into grep -q; the seeded line is the red proof. Use: grep -q PAT <<<"$var".
pipe_q_re='(printf|echo)[^|]*[|][[:space:]]*grep[[:space:]]+-[a-zA-Z]*q'
pipe_q_seed="$(mktemp)"; printf 'printf "%%s" "$x" \x7c grep -q y\n' > "$pipe_q_seed"
grep -qE "$pipe_q_re" "$pipe_q_seed" || { echo "PIPEFAIL: the check misses its seeded line"; fail=1; }
rm -f "$pipe_q_seed"
pipe_q_hits=$(git ls-files -z '*.sh' | xargs -0 grep -l 'pipefail' 2>/dev/null | while IFS= read -r f; do
  grep -nE "$pipe_q_re" "$f" | sed "s#^#$f:#" || true; done || true)
if [ -n "$pipe_q_hits" ]; then
  echo "PIPEFAIL: printf or echo piped into grep -q under pipefail; use grep -q PAT <<<\"\$var\":"
  sed 's/^/PIPEFAIL:   /' <<<"$pipe_q_hits"; fail=1
fi

[ $fail -eq 0 ] && echo "validate.sh: OK"
exit $fail

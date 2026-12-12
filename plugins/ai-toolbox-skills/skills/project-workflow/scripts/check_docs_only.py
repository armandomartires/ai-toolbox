#!/usr/bin/env python3
"""Decide whether a change qualifies for the docs-only fast lane.

Standard library only (Python 3.8+). Configuration is the `fast_lane` section of
`.ai-workflow.json` (references/docs-only-fast-lane.md). The lane is OFF unless
`fast_lane.enabled` is true.

A change qualifies when ALL of these hold:
  - the lane is enabled;
  - the full list of changed paths is known and not empty (a diff that cannot be
    listed in full is never docs-only);
  - every changed path matches `allow` and none matches `deny` or `protected`
    (defaults: the whole `.ai/` layer except `decisions/`);
  - none of `blocking_labels` is on the change (default none: the project
    lists its own, for example a high-risk or a hold label);
  - it is not a plan MR when `plan_mrs` is `excluded` (the default): a change
    that ADDS a task brief that is not done yet, because a plan often signs off
    a later live change and the owner may want to see it.

USAGE
    check_docs_only.py verdict [--base REF] [--head REF] [--paths-from-stdin]
                               [--labels a,b] [--repo DIR] [--json]
        Print the verdict. Exit 0 if it qualifies, 1 if not, 2 on a usage error.
    check_docs_only.py guard   [same options] [--claims-docs-only]
        The CI step. Exit 1 only when the change CLAIMS the lane (it carries the
        `claim_label`, default `docs-only`, or --claims-docs-only is given) yet
        does not qualify, and print the offending paths. Exit 0 while the lane is
        disabled. A label can never widen the lane: the paths decide.

The merge service must run the same test itself, with its own copy of this file
from the target branch, because a branch can weaken the guard it is tested by.
"""
import argparse
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import ai_index  # noqa: E402


def glob_to_re(pattern):
    """`**` crosses directories, `*` and `?` do not."""
    out, i = [], 0
    while i < len(pattern):
        c = pattern[i]
        if pattern.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif c == "*":
            out.append("[^/]*")
            i += 1
        elif c == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(c))
            i += 1
    return re.compile("^" + "".join(out) + "$")


def matches(path, patterns):
    return any(glob_to_re(p).match(path) for p in patterns)


def expand(patterns, root):
    return [p.replace("<root>", root.strip("/")) for p in patterns]


def git_paths(repo, base, head):
    """(changed paths, added paths) between merge-base(base, head) and head."""
    def run(*a):
        return subprocess.run(["git", "-C", repo] + list(a), capture_output=True,
                              text=True, check=True).stdout
    mb = run("merge-base", base, head).strip()
    changed = run("diff", "--name-only", "--no-renames", mb, head).splitlines()
    added = run("diff", "--name-only", "--no-renames", "--diff-filter=A", mb, head).splitlines()
    return changed, added


def is_plan_mr(repo, root, added, head_text_reader):
    """True if an added brief is not done yet."""
    for p in added:
        if re.match(r"^%s/tasks/S\d{3}\.T\d{3}_[^/]+\.md$" % re.escape(root.strip("/")), p):
            text = head_text_reader(p)
            m = re.search(r"^\*\*Status\*\*:[ \t]*(.*)$", text or "", re.M)
            state = ai_index.classify(m.group(1) if m else None)
            if state not in ("done", "cancelled"):
                return True
    return False


def verdict(repo, root, cfg, changed, added, labels, reader):
    lane = cfg["fast_lane"]
    why = []
    if not lane["enabled"]:
        return False, ["the fast lane is disabled (fast_lane.enabled is false)"], []
    if not changed:
        return False, ["no changed paths could be listed"], []
    allow = expand(lane["allow"], root)
    deny = expand(lane["deny"] + lane["protected"], root)
    bad = [p for p in changed if not matches(p, allow) or matches(p, deny)]
    if bad:
        why.append("paths outside the lane: %d" % len(bad))
    blocking = [l for l in labels if l in lane["blocking_labels"]]
    if blocking:
        why.append("blocking label: %s" % ", ".join(blocking))
    if lane["plan_mrs"] == "excluded" and is_plan_mr(repo, root, added, reader):
        why.append("a plan MR (adds a task brief that is not done): plan_mrs is excluded")
    return (not why), why, bad


def main(argv=None):
    ap = argparse.ArgumentParser(prog="check_docs_only.py")
    ap.add_argument("command", choices=("verdict", "guard"))
    ap.add_argument("--repo", default=".")
    ap.add_argument("--root")
    ap.add_argument("--base", default="origin/HEAD")
    ap.add_argument("--head", default="HEAD")
    ap.add_argument("--paths-from-stdin", action="store_true")
    ap.add_argument("--labels", default="")
    ap.add_argument("--claims-docs-only", action="store_true")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)
    try:
        repo = os.path.abspath(args.repo)
        root = ai_index.layout_root(repo, args.root)
        cfg = ai_index.load_config(repo)
    except ai_index.Refusal as exc:
        print("check_docs_only.py: %s" % exc, file=sys.stderr)
        return 2
    labels = [l.strip() for l in args.labels.split(",") if l.strip()]
    added = []
    try:
        if args.paths_from_stdin:
            changed = [l.strip() for l in sys.stdin.read().splitlines() if l.strip()]
        else:
            changed, added = git_paths(repo, args.base, args.head)
    except (OSError, subprocess.CalledProcessError):
        changed = []

    def reader(p):
        try:
            with open(os.path.join(repo, p), encoding="utf-8", errors="replace") as fh:
                return fh.read()
        except OSError:
            return None

    ok, why, bad = verdict(repo, root, cfg, changed, added, labels, reader)
    if args.json:
        print(json.dumps({"docs_only": ok, "reasons": why, "offending_paths": bad}))
    else:
        print("docs-only: yes" if ok else "docs-only: no (%s)" % "; ".join(why))
        for p in bad:
            print("  outside the lane: %s" % p)
    if args.command == "verdict":
        return 0 if ok else 1
    if not cfg["fast_lane"]["enabled"]:
        return 0                      # the lane is off: nothing to guard
    claims = args.claims_docs_only or cfg["fast_lane"]["claim_label"] in labels
    if ok or not claims:
        return 0
    print("check_docs_only.py: this change claims the docs-only lane but does not qualify; "
          "remove the listed paths or the `%s` label (a human approval is then needed)"
          % cfg["fast_lane"]["claim_label"], file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

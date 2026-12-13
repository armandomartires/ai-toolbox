#!/usr/bin/env bash
# A repository's one home: ~/work/<its full GitLab path> (ADR-0074 in
# ai-toolbox), the path taken from origin's URL with the host, port,
# credentials and .git removed. A Windows-only project has the same path under
# C:\Users\<user>\work. Worktrees sit beside it, in <home>-worktrees/.
#
# Usage:
#   repo-home.sh path [DIR] [--windows]
#       Print the home of the repository DIR (default: the current folder) is
#       in, the same from any of its worktrees. --windows prints the Windows
#       form. Exit 1 when it has no origin, or origin is not a forge URL.
#   repo-home.sh clone <group/.../name>
#       git clone $GITLAB_URL/<path>.git into its home. Refuses an existing
#       home (exit 1) and a missing $GITLAB_URL or a bad path (exit 2).
#   repo-home.sh audit [--max-depth N] ROOT...
#       Read-only. Lists, one line each: `away` (a checkout not at its home:
#       current → home), `duplicate` (one origin path in two places), `worktree`
#       (one not beside or inside its main checkout), and, uncounted,
#       `exception` (.ai-workflow.json's session.home_exception) and
#       `no-origin`. Exit 1 when an away, duplicate or worktree line is listed.
#
# Bases: $REPO_HOME_BASES, colon-separated, the first being where `path` and
# `clone` point (default: ~/work, then /mnt/c/Users/<user>/work where it
# exists, the Windows user being $REPO_HOME_WINUSER, else $USER). Nothing is
# ever moved or deleted: moving a checkout is the owner's step.
# Owned by project-workflow: run it from the installed skill.
set -uo pipefail
REPO_HOME_SELF="$0" exec python3 - "$@" <<'PY'
import json, os, re, subprocess, sys
from urllib.parse import urlsplit

USAGE_LINES = (2, 26)
SEG = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9._-]*$")
PRUNE = {"node_modules", ".venv", "venv", "__pycache__", ".tox", ".mypy_cache",
         ".pytest_cache", ".cache", "$RECYCLE.BIN", "System Volume Information", ".Trash"}
for v in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
    os.environ.pop(v, None)


def die(code, msg):
    print("repo-home.sh: " + msg, file=sys.stderr)
    sys.exit(code)


def usage(code):
    try:
        with open(os.environ.get("REPO_HOME_SELF", ""), encoding="utf-8") as fh:
            lines = fh.read().splitlines()[USAGE_LINES[0] - 1:USAGE_LINES[1]]
        text = "\n".join(re.sub(r"^# ?", "", l) for l in lines)
    except OSError:
        text = "usage: repo-home.sh path|clone|audit ..."
    print(text, file=sys.stderr if code else sys.stdout)
    sys.exit(code)


def winuser():
    return os.environ.get("REPO_HOME_WINUSER") or os.environ.get("USER", "")


def bases():
    env = os.environ.get("REPO_HOME_BASES")
    if env:
        return [os.path.abspath(b) for b in env.split(":") if b]
    out = [os.path.join(os.path.expanduser("~"), "work")]
    win = "/mnt/c/Users/%s/work" % winuser()
    if os.path.isdir(win):
        out.append(win)
    return out


def git(d, *args):
    r = subprocess.run(["git", "-C", d] + list(args), capture_output=True, text=True)
    return r.returncode, r.stdout.strip()


def forge_path(url):
    """origin's URL → group/.../name, or None for a local path or file://."""
    url = url.strip()
    if re.match(r"^[A-Za-z][A-Za-z0-9+.-]*://", url):
        u = urlsplit(url)
        if u.scheme == "file" or not u.hostname:
            return None
        path = u.path
    else:
        m = re.match(r"^(?:[^@/\\\s]+@)?[A-Za-z0-9.-]+:(?!//)(.+)$", url)
        if not m or re.match(r"^[A-Za-z]:[\\/]", url):
            return None
        path = m.group(1)
    path = path.strip("/")
    if path.endswith(".git"):
        path = path[:-4]
    segs = path.split("/")
    if not path or any(not SEG.match(s) for s in segs):
        return None
    return path


def origin_path(d):
    rc, url = git(d, "config", "--get", "remote.origin.url")
    if rc != 0 or not url:
        return None, "no origin"
    p = forge_path(url)
    return p, (None if p else "origin is not a forge URL")


def cmd_path(args):
    d, windows = None, False
    for a in args:
        if a == "--windows":
            windows = True
        elif a.startswith("-") or d is not None:
            usage(2)
        else:
            d = a
    d = d or os.getcwd()
    if git(d, "rev-parse", "--git-dir")[0] != 0:
        die(2, "not inside a git repository (%s)" % d)
    p, why = origin_path(d)
    if not p:
        die(1, "%s: %s, so it has no home" % (d, why))
    if windows:
        print("C:\\Users\\%s\\work\\%s" % (winuser(), p.replace("/", "\\")))
    else:
        print(os.path.join(bases()[0], p))


def cmd_clone(args):
    if len(args) != 1:
        usage(2)
    p = args[0].strip("/")
    if p.endswith(".git"):
        p = p[:-4]
    if not p or any(not SEG.match(s) for s in p.split("/")):
        die(2, "%r is not a GitLab path (group/.../name)" % args[0])
    base = os.environ.get("GITLAB_URL", "").rstrip("/")
    if not base:
        die(2, "set $GITLAB_URL to the forge's base URL; no host name is written here")
    home = os.path.join(bases()[0], p)
    if os.path.exists(home):
        die(1, "%s exists; it is this repository's home, or a folder in its way" % home)
    os.makedirs(os.path.dirname(home), exist_ok=True)
    r = subprocess.run(["git", "clone", "%s/%s.git" % (base, p), home])
    if r.returncode != 0:
        die(1, "git clone failed (exit %d)" % r.returncode)
    print(home)


def find_repos(roots, max_depth):
    """Every working tree (a folder holding .git) under the roots, symlinks and
    junctions not followed. The walk of repo-inventory's find_repos, kept here
    so this skill stands alone."""
    hits, stack = set(), [(r, 0) for r in roots]
    while stack:
        d, depth = stack.pop()
        try:
            entries = list(os.scandir(d))
        except OSError:
            continue
        if any(e.name == ".git" for e in entries):
            hits.add(os.path.realpath(d))
        if depth >= max_depth:
            continue
        for e in entries:
            if e.name == ".git" or e.name in PRUNE:
                continue
            try:
                if e.is_symlink() or not e.is_dir(follow_symlinks=False):
                    continue
            except OSError:
                continue
            stack.append((e.path, depth + 1))
    return sorted(hits)


def exception_of(d):
    try:
        with open(os.path.join(d, ".ai-workflow.json"), encoding="utf-8") as fh:
            v = json.load(fh).get("session", {}).get("home_exception", "")
    except (OSError, ValueError, AttributeError):
        return ""
    return v if isinstance(v, str) else ""


def cmd_audit(args):
    max_depth, roots = 6, []
    i = 0
    while i < len(args):
        if args[i] == "--max-depth" and i + 1 < len(args) and args[i + 1].isdigit():
            max_depth = int(args[i + 1]); i += 2
        elif args[i].startswith("-"):
            usage(2)
        else:
            roots.append(args[i]); i += 1
    if not roots:
        usage(2)
    for r in roots:
        if not os.path.isdir(r):
            die(2, "no such root: %s" % r)
    bs = bases()
    away, dup, wts, exc, noor = [], [], [], [], []
    by_path = {}
    for d in find_repos([os.path.abspath(r) for r in roots], max_depth):
        if os.path.isfile(os.path.join(d, ".git")):
            rc, common = git(d, "rev-parse", "--path-format=absolute", "--git-common-dir")
            main = os.path.realpath(os.path.dirname(common)) if rc == 0 else ""
            if main and not (d.startswith(main + "-worktrees" + os.sep) or d.startswith(main + os.sep)):
                wts.append("worktree  %s (of %s) → %s-worktrees/%s" % (d, main, main, os.path.basename(d)))
            continue
        p, why = origin_path(d)
        if not p:
            noor.append("no-origin %s (%s)" % (d, why))
            continue
        by_path.setdefault(p, []).append(d)
        why_not = exception_of(d)
        if why_not:
            exc.append("exception %s — %s" % (d, why_not))
        elif d not in [os.path.realpath(os.path.join(b, p)) for b in bs]:
            away.append("away      %s → %s" % (d, os.path.join(bs[0], p)))
    for p, ds in sorted(by_path.items()):
        if len(ds) > 1:
            dup.append("duplicate %s: %s" % (p, ", ".join(sorted(ds))))
    for line in away + dup + wts + exc + noor:
        print(line)
    n = len(away) + len(dup) + len(wts)
    print("repo-home.sh: %d to act on (%d away, %d duplicate, %d worktree); %d exception, %d no-origin"
          % (n, len(away), len(dup), len(wts), len(exc), len(noor)), file=sys.stderr)
    sys.exit(1 if n else 0)


argv = sys.argv[1:]
cmd = argv[0] if argv else ""
{"path": cmd_path, "clone": cmd_clone, "audit": cmd_audit}.get(
    cmd, lambda a: usage(0 if cmd in ("-h", "--help", "help") else 2))(argv[1:])
PY

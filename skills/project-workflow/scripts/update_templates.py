"""update-templates.sh's engine (S020.T010, ADR-0075); the rule is in its header."""
import hashlib, json, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SKILL = os.path.dirname(HERE)
SRC = os.environ.get("UPDATE_TEMPLATES_SRC") or os.path.join(SKILL, "templates")
HASHES = os.environ.get("UPDATE_TEMPLATES_HASHES") or os.path.join(HERE, "template-hashes.txt")
LOCK = ".templates.lock"
STUBS = {("tasks", "0000_TEMPLATE.md"), ("reviews", "0000_TEMPLATE.md"),
         ("sessions", "0000_TEMPLATE.md"), ("decisions", "ADR-0000-TEMPLATE.md")}
USAGE = ("usage: update-templates.sh --into REPO (--check | --write [--accept PATH]... | --record)\n"
         "       update-templates.sh --verify-hashes | --record-hashes")


def managed(rel):
    parts = rel.split("/")
    if rel == "00.CONVENTIONS.md":
        return True
    if parts[0] == "reference" and len(parts) == 2 and rel.endswith(".md"):
        return True
    return len(parts) == 2 and (parts[0], parts[1]) in STUBS


def sha_bytes(b):
    return hashlib.sha256(b).hexdigest()


def sha_file(p):
    with open(p, "rb") as f:
        return sha_bytes(f.read())


def release():
    out = {}
    for d, _, files in os.walk(SRC):
        for n in files:
            rel = os.path.relpath(os.path.join(d, n), SRC).replace(os.sep, "/")
            if managed(rel):
                out[rel] = sha_file(os.path.join(SRC, rel))
    return out


def read_hashes():
    pairs = set()
    if os.path.isfile(HASHES):
        for line in open(HASHES, encoding="utf-8"):
            m = re.match(r"^([0-9a-f]{64})  (\S+)$", line.strip())
            if m:
                pairs.add((m.group(1), m.group(2)))
    return pairs


def write_hashes(pairs):
    with open(HASHES, "w", encoding="utf-8", newline="\n") as f:
        f.write("# Every sha256 a managed project-workflow template has been released with,\n"
                "# per path under templates/ (ADR-0075): update-templates.sh adopts a file\n"
                "# that matches one as unedited. Add to it with --record-hashes; never remove.\n")
        for h, p in sorted(pairs, key=lambda x: (x[1], x[0])):
            f.write("%s  %s\n" % (h, p))


def git_history():
    """(sha256, path) for every managed template in the git history of SRC."""
    pairs = set()
    try:
        top = subprocess.run(["git", "-C", SRC, "rev-parse", "--show-prefix"], capture_output=True,
                             text=True, check=True).stdout.strip()
        commits = subprocess.run(["git", "-C", SRC, "log", "--format=%H", "--", "."], capture_output=True,
                                 text=True, check=True).stdout.split()
    except (OSError, subprocess.CalledProcessError):
        return pairs
    for c in commits:
        tree = subprocess.run(["git", "-C", SRC, "ls-tree", "-r", "--full-name", "--name-only", c, "--", "."],
                              capture_output=True, text=True).stdout.split("\n")
        for full in filter(None, tree):
            rel = full[len(top):] if full.startswith(top) else full
            if managed(rel):
                blob = subprocess.run(["git", "-C", SRC, "show", "%s:%s" % (c, full)], capture_output=True)
                if blob.returncode == 0:
                    pairs.add((sha_bytes(blob.stdout), rel))
    return pairs


def skill_version():
    try:
        m = re.search(r'^\s*version:\s*"?([^"\s]+)', open(os.path.join(SKILL, "SKILL.md"), encoding="utf-8").read(), re.M)
        return m.group(1) if m else "unknown"
    except OSError:
        return "unknown"


def source_commit():
    r = subprocess.run(["git", "-C", SRC, "rev-parse", "HEAD"], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else "unknown"


def layout_root(repo):
    root = ".ai"
    p = os.path.join(repo, ".ai-layout.json")
    if os.path.isfile(p):
        try:
            root = json.load(open(p, encoding="utf-8")).get("root") or root
        except (OSError, ValueError):
            pass
    return root.rstrip("/")


def read_lock(path):
    base = {}
    if os.path.isfile(path):
        for line in open(path, encoding="utf-8"):
            m = re.match(r"^([0-9a-f]{64})  (\S+)$", line.rstrip("\n"))
            if m:
                base[m.group(2)] = m.group(1)
    return base


def lock_text(base):
    lines = ["# project-workflow templates lock (ADR-0075): the hash each managed template",
             "# had when copied or last updated. Written by update-templates.sh; do not edit.",
             "skill-version %s" % skill_version(), "source-commit %s" % source_commit()]
    lines += ["%s  %s" % (base[p], p) for p in sorted(base)]
    return "\n".join(lines) + "\n"


def planning_root(repo):
    root = layout_root(repo)
    rdir = os.path.join(repo, root)
    if not os.path.isdir(rdir):
        print("update-templates.sh: no planning root %s (from .ai-layout.json, default .ai); refused" % rdir,
              file=sys.stderr)
        return root, None
    return root, rdir


def record(repo):
    """Scaffolding's step: lock lines for the managed files that equal the release; no file changes."""
    root, rdir = planning_root(repo)
    if rdir is None:
        return 2
    lock_path = os.path.join(rdir, LOCK)
    base = read_lock(lock_path)
    for p, new in release().items():
        f = os.path.join(rdir, p)
        if p not in base and os.path.isfile(f) and sha_file(f) == new:
            base[p] = new
    if base:
        text = lock_text(base)
        if not os.path.isfile(lock_path) or open(lock_path, encoding="utf-8").read() != text:
            with open(lock_path, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
    print("update-templates.sh: %d template(s) recorded in %s/%s" % (len(base), root, LOCK))
    return 0


def update(repo, write, accept):
    root, rdir = planning_root(repo)
    if rdir is None:
        return 2
    rel_ = release()
    known = read_hashes()
    lock_path = os.path.join(rdir, LOCK)
    base = read_lock(lock_path)
    newbase = dict(base)
    show = lambda p: "%s/%s" % (root, p)
    local = {p: (sha_file(os.path.join(rdir, p)) if os.path.isfile(os.path.join(rdir, p)) else None)
             for p in set(rel_) | set(base)}
    present_dirs = {os.path.dirname(p) for p, h in local.items() if h and os.path.dirname(p)}
    todo = conflicts = 0
    for p in sorted(set(rel_) | set(base)):
        new, b, loc = rel_.get(p), base.get(p), local[p]
        if new is None:
            print("keep     %s (no longer released; left as it is)" % show(p))
            continue
        if p in accept:
            if loc is None:
                print("refuse   --accept %s: there is no such file" % show(p)); conflicts += 1
                continue
            newbase[p] = new
            print("accept   %s (your merge of the release's version is its base now)" % show(p))
            continue
        if loc is None:
            if b is None:
                if os.path.dirname(p) == "reference" or os.path.dirname(p) in present_dirs:
                    todo += 1; newbase[p] = new
                    print("add      %s (new in the release)" % show(p))
                    if write:
                        os.makedirs(os.path.dirname(os.path.join(rdir, p)), exist_ok=True)
                        with open(os.path.join(SRC, p), "rb") as s, open(os.path.join(rdir, p), "wb") as d:
                            d.write(s.read())
            elif new == b:
                print("keep     %s (deleted here; the release has not changed it)" % show(p))
            else:
                conflicts += 1
                print("conflict %s: deleted here and changed in the release; its version is %s.new" % (show(p), show(p)))
                if write:
                    with open(os.path.join(SRC, p), "rb") as s, open(os.path.join(rdir, p + ".new"), "wb") as d:
                        d.write(s.read())
            continue
        if loc == new:
            if b != new:
                newbase[p] = new
            continue
        if (b is None and (loc, p) in known) or (b is not None and loc == b):
            todo += 1; newbase[p] = new
            print("update   %s (%s, behind the release)" % (show(p), "unedited" if b else "adopted: an earlier release's text"))
            if write:
                with open(os.path.join(SRC, p), "rb") as s, open(os.path.join(rdir, p), "wb") as d:
                    d.write(s.read())
            continue
        if b is not None and new == b:
            print("keep     %s (a local change; the release has not changed it)" % show(p))
            continue
        conflicts += 1
        why = "edited here and changed in the release" if b else "no lock line and no release had this text"
        print("conflict %s: %s; the release's version is %s.new" % (show(p), why, show(p)))
        if write:
            with open(os.path.join(SRC, p), "rb") as s, open(os.path.join(rdir, p + ".new"), "wb") as d:
                d.write(s.read())
    lock_changes = sum(1 for p in set(newbase) | set(base) if newbase.get(p) != base.get(p))
    if not os.path.isfile(lock_path) and newbase:
        lock_changes = max(lock_changes, 1)
    if lock_changes and not write:
        print("lock     %s: %d line(s) to record" % (show(LOCK), lock_changes))
    if write and newbase:
        text = lock_text(newbase)
        old = open(lock_path, encoding="utf-8").read() if os.path.isfile(lock_path) else None
        if old is None or old.split("\n")[4:] != text.split("\n")[4:] or lock_changes:
            with open(lock_path, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
            print("lock     %s written" % show(LOCK))
    pending = todo + conflicts + (0 if write else lock_changes)
    if write:
        print("update-templates.sh: %s" % ("%d conflict(s) left: merge each <file>.new by hand, then "
              "--write --accept <path>" % conflicts if conflicts else "current"))
        return 1 if conflicts else 0
    print("update-templates.sh: %s" % ("current" if not pending else
          "%d to update or add, %d conflict(s); run --write" % (todo + (1 if lock_changes and not todo else 0), conflicts)))
    return 1 if pending else 0


def main(argv):
    if argv in (["-h"], ["--help"]):
        print(USAGE); return 0
    if argv == ["--verify-hashes"]:
        missing = sorted(set((h, p) for p, h in release().items()) - read_hashes())
        for h, p in missing:
            print("missing  %s  %s (run update-templates.sh --record-hashes)" % (h, p))
        print("update-templates.sh: %s" % ("every managed template's hash is recorded" if not missing
                                            else "%d hash(es) not in %s" % (len(missing), HASHES)))
        return 1 if missing else 0
    if argv == ["--record-hashes"]:
        pairs = read_hashes() | git_history() | set((h, p) for p, h in release().items())
        write_hashes(pairs)
        print("update-templates.sh: %d hash(es) in %s" % (len(pairs), HASHES))
        return 0
    repo, mode, accept, i = None, None, set(), 0
    while i < len(argv):
        a = argv[i]
        if a == "--into" and i + 1 < len(argv):
            repo = argv[i + 1]; i += 2
        elif a in ("--check", "--write", "--record") and mode is None:
            mode = a; i += 1
        elif a == "--accept" and i + 1 < len(argv):
            accept.add(argv[i + 1].strip("/")); i += 2
        else:
            print(USAGE, file=sys.stderr); return 64
    if not repo or not mode or (accept and mode != "--write"):
        print(USAGE, file=sys.stderr); return 64
    if mode == "--record":
        return 64 if accept else record(os.path.abspath(repo))
    return update(os.path.abspath(repo), mode == "--write", accept)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

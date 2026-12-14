#!/usr/bin/env python3
"""Check project-workflow's CHANGELOG.md against the release (S019.T050).

Adopted projects learn from it what a release asks of them, and doctor.sh
points them to it. This fails when:
  - SKILL.md's version has no `## <version>` entry;
  - an entry lacks exactly one `Adopted projects:` line;
  - the entries are not newest first.
Offline: it reads two files.
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKILL = os.path.join(ROOT, "skills/project-workflow/SKILL.md")
LOG = os.path.join(ROOT, "skills/project-workflow/CHANGELOG.md")
HEAD = re.compile(r"^## (\d+)\.(\d+)\.(\d+)\b", re.M)


def problems(version, text):
    out = []
    heads = list(HEAD.finditer(text))
    vers = [tuple(int(x) for x in m.groups()) for m in heads]
    if version not in vers:
        out.append("no entry for %s, the version SKILL.md names" % ".".join(map(str, version)))
    if vers != sorted(vers, reverse=True):
        out.append("entries are not newest first")
    for i, m in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(text)
        n = len(re.findall(r"^Adopted projects: \S", text[m.start():end], re.M))
        if n != 1:
            out.append("%s has %d `Adopted projects:` lines, not 1" % (m.group(0)[3:], n))
    return out


def main(argv):
    if argv[1:] == ["--self-test"]:
        good = "## 2.0.0 — x\n\nAdopted projects: nothing to do.\n\n## 1.0.0\n\nAdopted projects: run it.\n"
        bad = "## 1.0.0\n\n## 2.0.0\n\nAdopted projects: a.\nAdopted projects: b.\n"
        if problems((2, 0, 0), good) or len(problems((3, 0, 0), bad)) != 4:
            print("check-release-notes: self-test failed: %r %r"
                  % (problems((2, 0, 0), good), problems((3, 0, 0), bad)))
            return 1
        return 0
    m = re.search(r'^\s*version:\s*"?(\d+)\.(\d+)\.(\d+)', open(SKILL, encoding="utf-8").read(), re.M)
    if not m:
        print("RELEASE-NOTES: no version in %s" % SKILL)
        return 1
    if not os.path.isfile(LOG):
        print("RELEASE-NOTES: %s is missing" % LOG)
        return 1
    errs = problems(tuple(int(x) for x in m.groups()), open(LOG, encoding="utf-8").read())
    for e in errs:
        print("RELEASE-NOTES: CHANGELOG.md: %s" % e)
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

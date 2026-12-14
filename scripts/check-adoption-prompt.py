#!/usr/bin/env python3
"""Check the adoption prompt against the project-workflow scripts it names (S020.T012).

docs/operations/playbooks/adopt-session-model.md is sent to other projects'
agents unchanged, so a renamed script, subcommand or flag would send them a
command that fails. This fails when the prompt:
  - keeps a `<<placeholder>>` from the owner's draft;
  - names a `$PW/<script>` that skills/project-workflow/scripts/ lacks, or a
    `$PW/../<path>` that the skill lacks;
  - gives such a script a subcommand or `--flag` its --help does not mention;
  - names a release, "`ai-toolbox-skills` A (`project-workflow` B)", other
    than the current one (plugin-versions.json, SKILL.md), or names none in
    its header and its prompt (S019.T050: an old copy went out unnoticed).
Offline and hermetic: it runs only each script's --help.
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROMPT = os.path.join(ROOT, "docs/operations/playbooks/adopt-session-model.md")
PW = os.path.join(ROOT, "skills/project-workflow/scripts")
# Arguments run to the end of the command; a <placeholder> (one or more words)
# is skipped, not an end, so the flags after it are checked too (S019.T038).
CALL = re.compile(r"\$PW/([\w.-]+\.(?:sh|py))((?:[ \t]+(?:<[^<>\n`]*>|[^\s`$<>|]+))*)")
REL = re.compile(r"\$PW/\.\./([\w./-]+)")
RELEASE = re.compile(r"`ai-toolbox-skills` (\d+\.\d+\.\d+) \(`project-workflow` (\d+\.\d+\.\d+)\)")


def current_release():
    import json
    plug = json.load(open(os.path.join(ROOT, "scripts/plugin-versions.json")))
    skill = open(os.path.join(PW, "..", "SKILL.md"), encoding="utf-8").read()
    pw = re.search(r'^\s*version:\s*"?([\d.]+)', skill, re.M).group(1)
    return plug["plugins"]["ai-toolbox-skills"]["version"], pw


def release_problems(text, release):
    named = RELEASE.findall(text)
    out = ["names `ai-toolbox-skills` %s (`project-workflow` %s); the release is %s (%s)"
           % (a, b, release[0], release[1]) for a, b in named if (a, b) != release]
    if len(named) < 2:
        out.append("names the release %d time(s); its header and its prompt each name it" % len(named))
    return out


def help_text(script, cache={}):
    if script not in cache:
        r = subprocess.run(["bash", os.path.join(PW, script), "--help"],
                           capture_output=True, text=True, timeout=30)
        cache[script] = r.stdout + r.stderr
    return cache[script]


def problems(text):
    out = []
    for m in re.finditer(r"<<[^<>\n]+>>", text):
        out.append("placeholder left: %s" % m.group(0))
    for m in REL.finditer(text):
        if not os.path.exists(os.path.join(PW, "..", m.group(1))):
            out.append("no such file in the skill: $PW/../%s" % m.group(1))
    for m in CALL.finditer(text):
        script = m.group(1)
        args = re.sub(r"<[^<>\n`]*>", " ", m.group(2)).split()
        if not os.path.isfile(os.path.join(PW, script)):
            out.append("no such script: $PW/%s" % script)
            continue
        usage = help_text(script)
        words = [a for a in args if a.startswith("--")]
        if args and re.fullmatch(r"[a-z]+", args[0]):
            words.insert(0, args[0])          # a subcommand: path, add, write ...
        for w in words:
            if not re.search(r"(?<![\w-])%s(?![\w-])" % re.escape(w), usage):
                out.append("$PW/%s: %s is not in its --help" % (script, w))
    return out


def main(argv):
    if argv[1:] == ["--self-test"]:
        bad = ("<<toolbox-version>> `$PW/gone.sh` `$PW/doctor.sh --nope`"
               " `$PW/handover.sh vanish` `$PW/../templates/none.md`"
               " `$PW/vendor-skill.sh --into . --dest <a path> --nope2`")
        found = problems(bad)
        good = problems("`bash $PW/doctor.sh --full` `$PW/../SKILL.md`"
                        " `$PW/vendor-skill.sh --into . --dest <a path> --write`")
        if len(found) != 6 or good:
            print("check-adoption-prompt: self-test failed: %r %r" % (found, good))
            return 1
        r = ("0.3.0", "13.7.0")
        ok = "`ai-toolbox-skills` 0.3.0 (`project-workflow` 13.7.0) x `ai-toolbox-skills` 0.3.0 (`project-workflow` 13.7.0)"
        old = "`ai-toolbox-skills` 0.2.0 (`project-workflow` 13.5.0) x `ai-toolbox-skills` 0.3.0 (`project-workflow` 13.7.0)"
        if release_problems(ok, r) or len(release_problems(old, r)) != 1 or len(release_problems("", r)) != 1:
            print("check-adoption-prompt: release self-test failed")
            return 1
        return 0
    with open(PROMPT, encoding="utf-8") as f:
        text = f.read()
    errs = problems(text) + release_problems(text, current_release())
    for e in errs:
        print("ADOPTION-PROMPT: %s" % e)
    if not CALL.search(text):
        print("ADOPTION-PROMPT: names no $PW script; the check would prove nothing")
        return 1
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

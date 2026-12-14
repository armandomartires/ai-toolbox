"""push-delete-guard: deny deleting a remote branch by a `:branch` refspec (S019.T037).

A PreToolUse hook on Bash. Claude Code's permission rules cannot say "a push
argument that starts with a colon": a trailing `:*` is their legacy form of a
trailing `*` (code.claude.com/docs/en/permissions, *Wildcard patterns*, read
2026-12-14), so `Bash(git push * :*)` did not mean what it said. This reads
the command instead.

It denies a `git push` (after git's global options: -C <dir>, -c <k=v>,
--git-dir=..., and the like) that has an argument `:<ref>`, or `+:<ref>`, in
any simple command of the line (split at ;, &&, ||, |, &, newlines), run
as `git` or through the runbook's `vgit_*` push helpers. It decides nothing
otherwise: an ordinary push still meets the `ask` rule. A bare
`:` (push the matching branches) is not a delete. Text inside quotes is one
word, so `echo "git push origin :x"` is no push. Input it cannot parse gets
no decision; this is a guard beside the ask rule, not a boundary (a push
reached through an alias or a script is not seen).
Exit 0 always; a deny is the JSON on stdout.
"""
import json
import shlex
import sys

SEPARATORS = {";", "&&", "||", "|", "&", "\n", "(", ")", ";;", "|&"}
# git's global options that take their value as the next word.
VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--exec-path",
              "--super-prefix", "--config-env"}


def simple_commands(line):
    lex = shlex.shlex(line, posix=True, punctuation_chars=";&|()\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    words, out = [], []
    for tok in lex:
        if tok in SEPARATORS or (tok and set(tok) <= set(";&|()\n")):
            if words:
                out.append(words)
            words = []
        else:
            words.append(tok)
    if words:
        out.append(words)
    return out


def deleted_ref(words):
    """The `:ref` a `git push` in these words deletes, else None."""
    i = 0
    while i < len(words) and "=" in words[i] and not words[i].startswith("-"):
        i += 1                                   # leading VAR=value assignments
    if i < len(words) and words[i] in ("command", "exec", "env", "nohup", "time"):
        i += 1
    prog = words[i].rsplit("/", 1)[-1] if i < len(words) else ""
    if prog != "git" and not prog.startswith("vgit_"):   # vgit_origin: the push helper
        return None
    i += 1
    while i < len(words) and words[i].startswith("-"):
        i += 2 if words[i] in VALUE_OPTS else 1
    if i >= len(words) or words[i] != "push":
        return None
    for arg in words[i + 1:]:
        ref = arg[1:] if arg.startswith("+") else arg
        if ref.startswith(":") and len(ref) > 1:
            return arg
    return None


def decide(command):
    try:
        cmds = simple_commands(command)
    except ValueError:                           # unbalanced quotes: no decision
        return None
    for words in cmds:
        ref = deleted_ref(words)
        if ref:
            return ("push-delete-guard (S019.T037): `%s` deletes a remote branch. "
                    "Deleting one is the owner's step; ask them." % ref)
    return None


def main():
    try:
        data = json.load(sys.stdin)
        command = data.get("tool_input", {}).get("command", "")
    except (ValueError, AttributeError):
        return 0
    if not isinstance(command, str) or "push" not in command:
        return 0
    reason = decide(command)
    if reason:
        json.dump({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                          "permissionDecision": "deny",
                                          "permissionDecisionReason": reason}}, sys.stdout)
        sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

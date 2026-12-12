#!/usr/bin/env bash
# Deploy skills to agent clients, emit agent roles, list mods for Claude
# Code, and print MCP registration commands.
#
# Usage: install.sh [link|copy] [--client claude-code|opencode|codex|lm-studio-bionic|all]
#                   [--bionic-project DIR] [--only NAME[,NAME...]]
#        install.sh --status [--only NAME[,NAME...]]
#
# Selection (TASK-0164). By default every component is deployed. To deploy
# only some, name them, from skills/, agents/, mcp-servers/ and mods/ alike:
#   --only a,b          for this run (repeatable), overriding the file;
#   install.selection   at the repo root, gitignored, one name per line, `#`
#                       comments -- read by every run, --status included.
# Names are checked before anything is written: an unknown name, or a
# selection naming nothing, exits 2. A component that is NOT selected leaves
# the client: its skill link to this checkout is removed, and its emitted
# agent file is pruned (ADR-0026, amended). Both come back by re-running with
# it selected. A copy, a link elsewhere and a file this repo did not write
# are never removed; a left copy is reported. MCP commands are printed only
# for selected servers.
#
# link (default) symlinks skills into each client's skills dir.
# copy is the fallback for checkouts
# where symlinks are unavailable. The mode applies to SKILLS ONLY: agents
# are generated per client (ADR-0018), so they have no link or copy mode.
#
# On Windows (Git Bash, MSYS, Cygwin) link makes a directory JUNCTION, not
# `ln -s`: without MSYS=winsymlinks set, Git Bash's `ln -s` silently COPIES,
# so "link" left copies that every later commit made stale (TASK-0160 found
# 5.2.1 installed against 6.2.0). A junction needs no admin rights and no
# Developer Mode. Every link is verified after it is made.
#
# --status prints, per client and skill, whether the install is a link to
# this checkout or a copy, and its version against the repo's; and, per mod,
# whether Claude Code's settings list it from this checkout. A report, not a
# gate: nothing in validate.sh or CI calls it (ADR-0009).
#
# Mod ports (TASK-0254, TASK-0255). A mod with an opencode/ folder is
# copied into OpenCode's config dir by the opencode step, and one with a
# codex/ folder into ~/.codex/plugins/ by the codex step, when ~/.codex
# exists; see mod_ports below.
#
# Codex (TASK-0281, ADR-0065). A client row like the others: skills go to
# ~/.agents/skills/, the user folder Codex scans, as copies with the
# Claude-only keys stripped, a hand-invoked skill carrying agents/openai.yaml
# with allow_implicit_invocation: false instead of disable-model-invocation;
# agents are emitted to ~/.codex/agents/ (none today: every role is refused
# for Codex, see docs/registry.md "Port parity"); and configs/codex/hooks.json
# (the Stop fast check) is merged into THIS checkout's .codex/hooks.json,
# which Codex runs only once the person trusts it.
#
# Worktree hooks (TASK-0261, ADR-0023). The claude-code step also merges
# configs/claude-code/settings.hooks.json (WorktreeCreate and WorktreeRemove,
# which put Claude Code's worktrees beside the repo, not inside it) into
# THIS checkout's .claude/settings.json, created if absent. Other hooks are
# kept, and a file that does not parse is never written.
#
# Permissions and sandbox (TASK-0276, Q13=C). The claude-code step also merges
# configs/claude-code/settings.permissions.json (deny Read of .env*, deny
# force-push, ask on push and WebFetch) into the same project settings, for
# every install. The sandbox block (settings.sandbox.json) is for unattended
# runs only: `--unattended` writes it, with the permission rules, to
# .claude/settings.unattended.json, which the unattended driver passes to
# `claude --settings`; settings.json never gets it. No launcher passes it
# yet (TASK-0284 wires the Agent SDK runner). It fails when a fragment is
# missing. The sandbox keys are overwritten from the fragment, so a weakened
# value does not survive a re-run; --status reports it. Lists are merged without
# duplicates, an existing scalar is kept, a file that does not parse is never
# written.
#
# Mod status (issue #5): every mod line names its status.json status, e.g.
# [experimental]. A label only: what is deployed does not depend on it.
#
# Mods (TASK-0222). Claude Code loads a mod in development from the folders
# CLAUDE_CODE_PLUGIN_DIRS names, an `env` entry of ~/.claude/settings.json.
# A mod's Claude plugin is mods/<name>/claude (ADR-0054). The claude-code
# step sets it to every selected mod in THIS checkout, in
# this host's paths and separator (`;` and C:\ paths under Git Bash, `:`
# elsewhere), and CLAUDE_CODE_PLUGIN_DIR_WATCH=1 when unset. Each host -
# Windows, WSL, an SSH machine - has its own settings file, so run this
# once on each, from that host's checkout. The merge keeps an entry that is
# not a repo mod, replaces a repo mod's entry from another checkout (and
# says so), and drops a deselected mod's entry only when it points here.
# A settings.json that does not parse is never written: the run fails. It
# takes effect in the next session. Before this, the list was written by
# hand per host, and each new mod went missing until someone noticed.
#
# Overwrite policy (TASK-0006): a client target is replaced only when this
# repo owns a skill of that name, and replacing a pre-existing non-symlink
# directory is always announced. Skills the repo does not own are never
# touched. Clients whose config dir is absent are skipped, not created.
#
# Bionic (LM Studio) takes --bionic-project DIR and deploys to
# DIR/.agents/skills/ only. Its GLOBAL skills target is approval-gated by
# the vendor and is never written by this script (TASK-0072, B-018). A run
# without that flag touches no Bionic path at all.
set -euo pipefail
cd "$(dirname "$0")/.."

MODE="link"
WANT_CLIENT="all"
BIONIC_PROJECT=""
STATUS=0 UNATTENDED=0
ONLY="" ONLY_SET=0
while [ $# -gt 0 ]; do
  case "$1" in
    link|copy) MODE="$1" ;;
    --status)  STATUS=1 ;;
    --unattended) UNATTENDED=1 ;;
    --only)    shift; ONLY="${ONLY:+$ONLY,}${1:-}"; ONLY_SET=1 ;;
    --only=*)  ONLY="${ONLY:+$ONLY,}${1#*=}"; ONLY_SET=1 ;;
    --client)  shift; WANT_CLIENT="${1:-all}" ;;
    --client=*) WANT_CLIENT="${1#*=}" ;;
    --bionic-project) shift; BIONIC_PROJECT="${1:-}" ;;
    --bionic-project=*) BIONIC_PROJECT="${1#*=}" ;;
    -h|--help)
      # Prints the leading comment block, however long it grows. This was a
      # fixed `sed -n '2,13p'` until TASK-0072 added four lines above and
      # silently truncated the help — a line-number range is a second-hand
      # claim about a file that edits invalidate without failing anything.
      awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"
      exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ "$UNATTENDED" -eq 1 ] && [ "$WANT_CLIENT" != all ] && [ "$WANT_CLIENT" != claude-code ]; then
  echo "--unattended writes Claude Code settings; it cannot be combined with --client $WANT_CLIENT" >&2
  exit 2
fi

WINDOWS_LINKS=0
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WINDOWS_LINKS=1 ;; esac

# --- Selection (TASK-0164) ---------------------------------------------------
# One namespace across the three deployable kinds, built from the same skips
# the deploy loops use. Space-delimited strings, not associative arrays, so
# this stays bash 3 compatible.
SKILL_NAMES=" " ROLE_NAMES=" " SERVER_NAMES=" " MOD_NAMES=" "
for d in skills/*; do
  n=$(basename "$d"); case "$n" in _template*) continue ;; esac
  [ -f "$d/SKILL.md" ] && SKILL_NAMES="$SKILL_NAMES$n "
done
for d in agents/*; do
  n=$(basename "$d"); case "$n" in _template*) continue ;; esac
  [ -f "$d/agent.md" ] && ROLE_NAMES="$ROLE_NAMES$n "
done
for d in mcp-servers/*; do
  n=$(basename "$d"); case "$n" in _template*) continue ;; esac
  { [ -f "$d/pyproject.toml" ] || [ -f "$d/server.json" ]; } && SERVER_NAMES="$SERVER_NAMES$n "
done
# A mod is a Claude Code plugin with a hooks module, under mods/<name>/claude/
# (ADR-0040, ADR-0054).
for d in mods/*; do
  n=$(basename "$d"); case "$n" in _template*) continue ;; esac
  [ -f "$d/claude/.claude-plugin/plugin.json" ] && [ -d "$d/claude/hooks" ] && MOD_NAMES="$MOD_NAMES$n "
done
for n in $SKILL_NAMES $ROLE_NAMES $SERVER_NAMES $MOD_NAMES; do
  k=0
  for list in "$SKILL_NAMES" "$ROLE_NAMES" "$SERVER_NAMES" "$MOD_NAMES"; do
    [[ "$list" == *" $n "* ]] && k=$((k + 1))
  done
  if [ "$k" -gt 1 ]; then
    echo "component name '$n' exists in more than one of skills/, agents/, mcp-servers/, mods/;" >&2
    echo "  a selection could not say which. Rename one." >&2
    exit 2
  fi
done

SELECTION_FILE="install.selection"
SEL_SOURCE="all" SEL=" "
add_sel() { [[ "$SEL" == *" $1 "* ]] || SEL="$SEL$1 "; }
if [ "$ONLY_SET" -eq 1 ]; then
  SEL_SOURCE="--only"
  for n in ${ONLY//,/ }; do add_sel "$n"; done
elif [ -f "$SELECTION_FILE" ]; then
  SEL_SOURCE="$SELECTION_FILE"
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"; line="${line//$'\r'/}"
    for n in $line; do add_sel "$n"; done
  done < "$SELECTION_FILE"
fi
if [ "$SEL_SOURCE" != "all" ]; then
  if [ "$SEL" = " " ]; then
    echo "$SEL_SOURCE selects no components. Name at least one, or delete" >&2
    echo "  $SELECTION_FILE to deploy everything." >&2
    exit 2
  fi
  unknown=""
  for n in $SEL; do
    [[ "$SKILL_NAMES$ROLE_NAMES$SERVER_NAMES$MOD_NAMES" == *" $n "* ]] || unknown="$unknown $n"
  done
  if [ -n "$unknown" ]; then
    echo "unknown component(s) in $SEL_SOURCE:$unknown -- nothing was installed." >&2
    echo "  skills:     $SKILL_NAMES" >&2
    echo "  agents:     $ROLE_NAMES" >&2
    echo "  mcp-servers:$SERVER_NAMES" >&2
    echo "  mods:       $MOD_NAMES" >&2
    exit 2
  fi
  count=0; for n in $SEL; do count=$((count + 1)); done
  total=0; for n in $SKILL_NAMES $ROLE_NAMES $SERVER_NAMES $MOD_NAMES; do total=$((total + 1)); done
  echo "selection: $count of $total components, from $SEL_SOURCE"
fi
is_selected() { [ "$SEL_SOURCE" = "all" ] || [[ "$SEL" == *" $1 "* ]]; }

# The roles emit-agents.py is told to emit: absent means all.
EMIT_ONLY=()
if [ "$SEL_SOURCE" != "all" ]; then
  roles=""
  for n in $ROLE_NAMES; do is_selected "$n" && roles="${roles:+$roles,}$n"; done
  EMIT_ONLY=("--only=$roles")
fi

# Remove a link - a symlink or a junction - and never what it points at.
# NEVER `rm -rf` a link path: on a junction some tools recurse into the
# target, and the target is this repository's skill.
unlink_dir() {
  if [ "$WINDOWS_LINKS" -eq 1 ]; then
    MSYS_NO_PATHCONV=1 cmd /c rmdir "$(cygpath -w "$1")" >/dev/null
  else
    rm -f "$1"
  fi
}

# Link $2 to $1, then prove it: a "link" that is really a copy is how the
# installed skills went stale unnoticed (TASK-0160).
make_link() {
  local src="$1" dest="$2"
  [ -L "$dest" ] && unlink_dir "$dest"
  if [ "$WINDOWS_LINKS" -eq 1 ]; then
    MSYS_NO_PATHCONV=1 cmd /c mklink /J "$(cygpath -w "$dest")" "$(cygpath -w "$src")" >/dev/null
  else
    ln -s "$src" "$dest"
  fi
  if [ ! -L "$dest" ] || [ "$(cd "$dest" && pwd -P)" != "$(cd "$src" && pwd -P)" ]; then
    echo "ERROR: $dest is not a link to $src. Refusing to report it deployed." >&2
    exit 1
  fi
}

# The Claude Code skill controls (ADR-0060): top-level frontmatter keys other
# clients may reject. One list; the linter validates them, install.sh strips them.
CLAUDE_ONLY_KEYS='allowed-tools|disable-model-invocation|context'
has_claude_keys() { # has_claude_keys SKILL.md: any such key in the frontmatter?
  awk -v re="^($CLAUDE_ONLY_KEYS):" 'NR==1 && !/^---/ {exit 1} NR>1 && /^---/ {exit f?0:1} $0 ~ re {f=1} END {exit f?0:1}' "$1"
}
strip_claude_keys() { # strip_claude_keys SKILL.md: the file without them (and their continuations)
  awk -v re="^($CLAUDE_ONLY_KEYS):" '
    NR==1 {fm=1; print; next}
    fm && /^---/ {fm=0; print; next}
    fm && $0 ~ re {skip=1; next}
    fm && skip && /^[ 	]/ {next}
    {skip=0; print}' "$1"
}

# Deploy every non-template skill into $1, in mode $2, reporting as $3.
#
# Shared by the global CLIENTS loop below and the Bionic project path, which
# is the whole reason it is a function: the overwrite policy in it is load
# bearing (`ln -sfn` against a real directory silently links INSIDE it), and
# a second copy of that policy is a second thing to keep correct. The
# registry generator's duplicated per-section loops were removed for the
# same reason in TASK-0011.
deploy_skills() {
  local target="$1" mode="$2" label="$3" strip="${4:-}" d name dest smode
  mkdir -p "$target"
  for d in skills/*; do
    name=$(basename "$d")
    case "$name" in _template*) continue ;; esac
    [ -f "$d/SKILL.md" ] || continue
    dest="$target/$name"
    if ! is_selected "$name"; then
      # Only a link to THIS checkout's skill is ours to remove; it comes back
      # by re-running with the skill selected. A copy may hold local edits.
      if [ -L "$dest" ] && [ "$(cd "$dest" 2>/dev/null && pwd -P)" = "$(cd "$d" && pwd -P)" ]; then
        unlink_dir "$dest"
        echo "skill unlinked: $name -> $label (not selected)"
      elif [ -e "$dest" ] && [ ! -L "$dest" ]; then
        echo "  NOTICE: $name is not selected, but $dest is a copy; left in place"
      fi
      continue
    fi
    # A pre-existing real directory must be removed before linking:
    # `ln -sfn` against a real directory silently creates the link *inside*
    # it, leaving the stale skill in place and reporting success.
    if [ -L "$dest" ]; then
      unlink_dir "$dest"
    elif [ -e "$dest" ]; then
      echo "  NOTICE: replacing pre-existing directory $dest (repo owns skill '$name')"
      rm -rf "$dest"
    fi
    # A client that rejects unknown keys gets a COPY with the Claude-only
    # keys removed (TASK-0274, ADR-0060); a link would hand it the source.
    smode="$mode"
    if [ -n "$strip" ] && has_claude_keys "$d/SKILL.md"; then smode=copy; fi
    case "$smode" in
      link) make_link "$(pwd)/$d" "$dest" ;;
      copy) cp -r "$d" "$dest" ;;
    esac
    if [ "$smode" = copy ] && [ -n "$strip" ] && has_claude_keys "$d/SKILL.md"; then
      strip_claude_keys "$d/SKILL.md" > "$dest/SKILL.md.tmp" && mv "$dest/SKILL.md.tmp" "$dest/SKILL.md"
      echo "skill deployed: $name -> $label (copy, Claude-only keys stripped)"
    else
      echo "skill deployed: $name -> $label ($smode)"
    fi
  done
}

# Merge this checkout's mods into a Claude Code settings.json's
# CLAUDE_CODE_PLUGIN_DIRS (TASK-0222). $1 is the settings file, $2 is
# `write` or `status`. Python, because the file is JSON: a sed edit of it is
# how a hand fix wrote invalid escapes on 2026-11-04.
plugin_dirs() {
  local settings="$1" action="$2" sep=":" n p specs=""
  [ "$WINDOWS_LINKS" -eq 1 ] && sep=";"
  for n in $MOD_NAMES; do
    p="$(pwd)/mods/$n/claude"
    [ "$WINDOWS_LINKS" -eq 1 ] && p="$(cygpath -w "$p")"
    if is_selected "$n"; then specs="$specs$n|1|$p"$'\n'; else specs="$specs$n|0|$p"$'\n'; fi
  done
  # A linked worktree is not what sessions should load (ADR-0023): say so.
  local wt="" gd common
  if gd=$(git rev-parse --git-dir 2>/dev/null) && common=$(git rev-parse --git-common-dir 2>/dev/null) \
     && [ "$(cd "$gd" && pwd -P)" != "$(cd "$common" && pwd -P)" ]; then
    wt="  NOTICE: this checkout is a worktree; every session loads its mods until install.sh runs in the main checkout"
  fi
  PLUGIN_DIRS_WORKTREE="$wt" PLUGIN_DIRS_SPECS="$specs" python3 - "$settings" "$action" "$sep" <<'PYMERGE'
import json, os, sys
settings, action, sep = sys.argv[1:4]
KEY, WATCH = "CLAUDE_CODE_PLUGIN_DIRS", "CLAUDE_CODE_PLUGIN_DIR_WATCH"
mods = []  # (name, selected, path), in the repo's order
for line in os.environ["PLUGIN_DIRS_SPECS"].splitlines():
    if line:
        n, sel, p = line.split("|", 2)
        mods.append((n, sel == "1", p))


def norm(p):
    return os.path.normcase(os.path.normpath(p.strip()))


def base(p):
    # The mod an entry names, by either separator: a WSL entry read on Windows
    # and a Windows entry read in WSL both name their mod. A mod's plugin
    # folder is mods/<name>/claude (ADR-0054), so `claude` names its parent;
    # an entry from before that layout, mods/<name>, names the mod too and is
    # replaced.
    parts = p.strip().rstrip("\\/").replace("\\", "/").split("/")
    return parts[-2] if parts[-1] == "claude" and len(parts) > 1 else parts[-1]


def mod_of(e):
    b = base(e)
    return next((m for m in mods if m[0] == b), None)


data = {}
if os.path.exists(settings):
    try:
        with open(settings, encoding="utf-8") as f:
            text = f.read()
        data = json.loads(text) if text.strip() else {}
    except ValueError as e:
        print("ERROR: %s does not parse as JSON (%s); its mod list was not written."
              % (settings, e), file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict):
        print("ERROR: %s is not a JSON object; its mod list was not written."
              % settings, file=sys.stderr)
        sys.exit(1)
env = data.get("env") if isinstance(data.get("env"), dict) else {}
current = [e for e in str(env.get(KEY, "")).split(sep) if e.strip()]

def mod_status(p):
    # issue #5: a label only. Every mod is deployed as before; status.json
    # says how far its features have been verified live.
    try:
        with open(os.path.join(p, "status.json"), encoding="utf-8") as f:
            return json.load(f).get("status", "unknown")
    except (OSError, ValueError):
        return "unknown"

if action == "status":
    for n, sel, p in mods:
        hits = [e for e in current if base(e) == n]
        try:
            with open(os.path.join(p, ".claude-plugin", "plugin.json"), encoding="utf-8") as f:
                ver = json.load(f).get("version", "-")
        except (OSError, ValueError):
            ver = "-"
        if any(norm(e) == norm(p) for e in hits):
            state = "listed here"
        elif hits:
            state = "listed elsewhere: " + hits[0].strip()
        else:
            state = "absent"
        flag = ""
        if not sel:
            state += " (not selected)"
        elif state != "listed here":
            flag = "  MISSING"
        print("%-12s %-18s %-8s %s%s  [%s]" % ("claude-code", "mod:" + n, ver, state, flag, mod_status(p)))
    sys.exit(0)

kept, notes = [], []
for e in current:
    m = mod_of(e)
    if m is None:
        kept.append(e)          # not a repo mod: never ours to change
        continue
    n, sel, p = m
    if norm(e) == norm(p):
        if not sel:
            notes.append("mod unlisted: %s -> claude-code (not selected)" % n)
        continue                # put back below when selected
    if sel:
        notes.append("  NOTICE: %s was listed from %s; now from this checkout" % (n, e.strip()))
    else:
        kept.append(e)
        notes.append("  NOTICE: %s is not selected, but is listed from %s; left in place"
                     % (n, e.strip()))
ours = [p for n, sel, p in mods if sel]
value = sep.join(dict.fromkeys(kept + ours))
new_env = dict(env)
if value:
    new_env[KEY] = value
    new_env.setdefault(WATCH, "1")
else:
    new_env.pop(KEY, None)
if new_env == env:
    # Nothing changed: say only what is left in place, as a copy of a skill
    # is reported on every run.
    for line in notes:
        if "left in place" in line:
            print(line)
    sys.exit(0)
new = dict(data)
if new_env:
    new["env"] = new_env
else:
    new.pop("env", None)
tmp = settings + ".tmp"
with open(tmp, "w", encoding="utf-8", newline="\n") as f:
    json.dump(new, f, indent=2, ensure_ascii=False)
    f.write("\n")
os.replace(tmp, settings)
if os.environ.get("PLUGIN_DIRS_WORKTREE"):
    notes.append(os.environ["PLUGIN_DIRS_WORKTREE"])
for line in notes:
    print(line)
listed = [n for n, sel, _ in mods if sel]
if listed:
    print("mods listed: %s -> claude-code (%s in %s; from the next session)"
          % (", ".join(listed), KEY, settings))
    print("mod status: %s (labels only; see docs/registry.md)"
          % ", ".join("%s [%s]" % (n, mod_status(p)) for n, sel, p in mods if sel))
PYMERGE
}

# Merge configs/claude-code/settings.hooks.json (the WorktreeCreate and
# WorktreeRemove hooks, ADR-0023, TASK-0261) into THIS checkout's
# .claude/settings.json, the project settings. The fragment writes
# $CLAUDE_PROJECT_DIR; the merge replaces it with this checkout's absolute
# path, because the desktop app ran the hook with the variable EMPTY and
# bash looked for /configs/... (measured 2026-11-09, TASK-0261). On a
# Windows host the command is a cmd.exe command line that calls Git's
# bin\bash.exe by its full path: the Windows desktop runs hook commands
# through cmd.exe, so a bare `bash` is whatever PATH finds first (WSL's
# Linux bash here, which cannot open C:/... paths) and a shell expression
# is read by cmd ("'gb' is not recognized as an internal or external
# command", measured 2026-11-09). bin\bash.exe, not usr\bin\bash.exe: only
# the wrapper sets up Git Bash's PATH. $1 is
# `write` or `status`. Other hooks and keys are kept; an entry already
# present is not added twice; a file that does not parse is never written
# (the run fails).
worktree_hooks() {
  hooks_merge "$1" claude-code configs/claude-code/settings.hooks.json .claude/settings.json \
    "worktree hooks" hooks:worktree
}

# Codex's Stop hook (TASK-0281): the same stop-fast-check.sh, merged into this
# checkout's .codex/hooks.json. Codex sends `cwd` and `stop_hook_active` and
# continues the turn on exit 2 with stderr, as Claude Code does (its hooks
# docs, read 2026-11-12); it runs a project hook only once the person trusts it.
codex_hooks() {
  hooks_merge "$1" codex configs/codex/hooks.json .codex/hooks.json "stop fast check" hooks:stop
}

# Merge a hooks fragment into a project hooks file. $1 write or status, $2 the
# client, $3 the fragment, $4 the file under this checkout, $5 and $6 labels.
hooks_merge() {
  local action="$1" client="$2" frag="$3" file="$4" what="$5" tag="$6"
  [ -f "$frag" ] || return 0
  # --status must not create anything; only the write path makes the directory.
  if [ "$action" = write ]; then mkdir -p "$(dirname "$file")" || return 1; fi
  # The script path in the form git prints on this host (C:/... on Git Bash,
  # which bash.exe reads; /... elsewhere); the bash.exe path in cmd's own.
  local root gitwin=; root=$(pwd -W 2>/dev/null || pwd -P)
  if command -v cygpath >/dev/null 2>&1; then
    gitwin="$(cygpath -w / | sed 's#\\$##')\\bin\\bash.exe"   # C:\Program Files\Git\bin\bash.exe, as cmd.exe wants it
  fi
  python3 - "$(pwd)/$file" "$frag" "$action" "$root" "$gitwin" "$client" "$what" "$tag" <<'PYHOOKS'
import json, os, re, sys
settings, frag, action, root, gitwin, client, what, tag = sys.argv[1:9]
with open(frag, encoding="utf-8") as f:
    want = json.loads(f.read().replace("$CLAUDE_PROJECT_DIR", root)
                      .replace("$PROJECT_ROOT", root))["hooks"]
if gitwin:
    # `bash "<script>"` -> `"C:\...\Git\bin\bash.exe" "<script>"`, a cmd.exe line.
    def via_gitbash(cmd):
        m = re.fullmatch(r'bash ("[^"]+")', cmd)
        if not m:
            return cmd
        return '"%s" %s' % (gitwin, m.group(1))
    for groups in want.values():
        for g in groups:
            for h in g.get("hooks", []):
                h["command"] = via_gitbash(h["command"])
data = {}
if os.path.exists(settings):
    try:
        with open(settings, encoding="utf-8") as f:
            text = f.read()
        data = json.loads(text) if text.strip() else {}
    except ValueError as e:
        print("ERROR: %s does not parse as JSON (%s); its hooks were not written."
              % (settings, e), file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict) or not isinstance(data.get("hooks", {}), dict):
        print("ERROR: %s is not a JSON object with an object `hooks`; not written."
              % settings, file=sys.stderr)
        sys.exit(1)


def commands(groups):
    return {h.get("command") for g in groups if isinstance(g, dict)
            for h in g.get("hooks", []) if isinstance(h, dict)}


hooks = data.get("hooks", {})
missing = []
for event, groups in want.items():
    have = commands(hooks.get(event, []))
    todo = [g for g in groups if not commands([g]) <= have]
    if todo:
        missing.append((event, todo))
if action == "status":
    print("%-12s %-18s %s" % (client, tag,
          "present in " + settings if not missing else "MISSING from " + settings
          + " (" + ", ".join(e for e, _ in missing) + ")"))
    sys.exit(0)
if not missing:
    sys.exit(0)
new = dict(data)
new_hooks = dict(hooks)
for event, todo in missing:
    new_hooks[event] = list(hooks.get(event, [])) + todo
new["hooks"] = new_hooks
tmp = settings + ".tmp"
with open(tmp, "w", encoding="utf-8", newline="\n") as f:
    json.dump(new, f, indent=2, ensure_ascii=False)
    f.write("\n")
os.replace(tmp, settings)
print("hooks added: %s -> %s (%s in %s; from the next session)"
      % (", ".join(e for e, _ in missing), client, what, settings))
PYHOOKS
}

# Merge permission or sandbox fragments into a settings file (TASK-0276).
# $1 `write` or `status`, $2 the settings file, $3 the label, $4... fragments.
# Objects merge recursively, lists are unioned in order, an existing scalar is
# kept (the sandbox label overwrites them). An absent fragment is skipped; an unparsable file is never written.
settings_fragments() {
  local action="$1" target="$2" label="$3"; shift 3
  local frags=() f
  for f in "$@"; do [ -f "$f" ] && frags+=("$f"); done
  [ "${#frags[@]}" -gt 0 ] || return 0
  if [ "$action" = write ]; then mkdir -p "$(dirname "$target")" || return 1; fi
  python3 - "$target" "$action" "$label" "${frags[@]}" <<'PYFRAG'
import json, os, sys
target, action, label = sys.argv[1:4]
frags = sys.argv[4:]


# The sandbox label OVERWRITES scalars from the fragment: a weakened value
# (sandbox.enabled false) must not survive a re-run. Lists are still unioned,
# so a domain added locally stays.
force = label == "sandbox"


def merge(have, want):
    out = dict(have)
    for k, v in want.items():
        if k not in out:
            out[k] = v
        elif isinstance(out[k], dict) and isinstance(v, dict):
            out[k] = merge(out[k], v)
        elif force and not isinstance(v, (dict, list)):
            out[k] = v
        elif isinstance(out[k], list) and isinstance(v, list):
            out[k] = list(out[k]) + [x for x in v if x not in out[k]]
    return out


data = {}
if os.path.exists(target):
    try:
        with open(target, encoding="utf-8") as f:
            text = f.read()
        data = json.loads(text) if text.strip() else {}
    except ValueError as e:
        print("ERROR: %s does not parse as JSON (%s); its %s were not written."
              % (target, e, label), file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict):
        print("ERROR: %s is not a JSON object; not written." % target, file=sys.stderr)
        sys.exit(1)
new = data
for fr in frags:
    with open(fr, encoding="utf-8") as f:
        new = merge(new, json.load(f))
changed = new != data
if action == "status":
    print("%-12s %-18s %s" % ("claude-code", label,
          ("present in " if not changed else
           ("MISSING or WEAKENED in " if force else "MISSING from ")) + target))
    sys.exit(0)
if not changed:
    sys.exit(0)
tmp = target + ".tmp"
with open(tmp, "w", encoding="utf-8", newline="\n") as f:
    json.dump(new, f, indent=2, ensure_ascii=False)
    f.write("\n")
os.replace(tmp, target)
print("%s added -> claude-code (%s; from the next session)" % (label, target))
PYFRAG
}

# Both settings merges of the claude-code step. $1 is `write` or `status`.
claude_permissions() {
  local action="$1" d="configs/claude-code"
  if [ "$UNATTENDED" -eq 1 ]; then
    for f in "$d/settings.permissions.json" "$d/settings.sandbox.json"; do
      [ -f "$f" ] || { echo "ERROR: --unattended needs $f, which is missing; nothing written." >&2; return 1; }
    done
  fi
  settings_fragments "$action" "$(pwd)/.claude/settings.json" permissions "$d/settings.permissions.json" || return 1
  if [ "$UNATTENDED" -eq 1 ] || { [ "$action" = status ] && [ -f .claude/settings.unattended.json ]; }; then
    settings_fragments "$action" "$(pwd)/.claude/settings.unattended.json" sandbox       "$d/settings.permissions.json" "$d/settings.sandbox.json" || return 1
  fi
}

# Copy each selected mod's port for another client (TASK-0254, TASK-0255;
# ADR-0040 clause 2, amended). $1 is opencode or codex, $2 the client's
# config dir, $3 `write` or `status`. A port is mods/<name>/<client>/, a
# self-contained folder (its core/ modules are copies, check-mods.py rule
# 10), so it is always COPIED, whatever the skills mode, never linked
# (ADR-0018). Tests are left out. The copy carries a marker file, and a
# folder without it is someone else's: never replaced or removed.
#   opencode: the folder goes to <dir>/mods/<name>/, outside plugins/, so
#     OpenCode's scan of plugins/ never loads its helper modules as plugins;
#     plugins/<name>.ts is a one-line entry re-exporting its index.ts. The
#     TUI part (tui.tsx) is listed by hand under "plugin" in tui.json.
#   codex: the folder is the plugin bundle, <dir>/plugins/<name>/; Codex
#     loads it once a marketplace entry names it, after a restart. A port
#     with no .codex-plugin/plugin.json, the manifest Codex reads, is not
#     copied (S019.T027; check-mods.py rule 11 gates the source).
# A deselected mod's marked copy (and its entry file) is removed.
PORT_MARK=".ai-toolbox-mod"
mod_ports() {
  local client="$1" dir="$2" action="$3" n src dest entry state
  for n in $MOD_NAMES; do
    src="mods/$n/$client"
    [ -d "$src" ] || continue
    if [ "$client" = opencode ]; then
      dest="$dir/mods/$n" entry="$dir/plugins/$n.ts"
    else
      dest="$dir/plugins/$n" entry=""
    fi
    if [ "$action" = status ]; then
      if [ -f "$dest/$PORT_MARK" ]; then state="COPY of $(cat "$dest/$PORT_MARK")"
      elif [ -e "$dest" ]; then state="not written by this repo"
      else state="absent"; fi
      is_selected "$n" || state="$state (not selected)"
      printf '%-12s %-18s %s\n' "$client" "mod:$n" "$state"
      continue
    fi
    if [ -e "$dest" ] && [ ! -f "$dest/$PORT_MARK" ]; then
      echo "  mod $n: $dest was not written by this repo; left in place, not copied"
      continue
    fi
    if ! is_selected "$n"; then
      if [ -f "$dest/$PORT_MARK" ]; then
        rm -rf "$dest"
        [ -n "$entry" ] && [ -f "$entry" ] && grep -q '^// Written by ai-toolbox' "$entry" && rm -f "$entry"
        echo "  mod removed: $n ($client)"
      fi
      continue
    fi
    if [ "$client" = codex ] && [ ! -f "$src/.codex-plugin/plugin.json" ]; then
      echo "  mod $n: $src has no .codex-plugin/plugin.json, the manifest Codex reads; not copied"
      continue
    fi
    rm -rf "$dest"
    mkdir -p "$dest"
    (cd "$src" && find . -type f ! -name '*.test.*' | while IFS= read -r f; do
      mkdir -p "$dest/$(dirname "$f")" && cp "$f" "$dest/$f"
    done)
    echo "$(pwd)/$src" > "$dest/$PORT_MARK"
    if [ -n "$entry" ]; then
      if [ -e "$entry" ] && ! grep -q '^// Written by ai-toolbox' "$entry"; then
        echo "  mod $n: $entry was not written by this repo; left in place"
      else
        mkdir -p "$(dirname "$entry")"
        printf '// Written by ai-toolbox scripts/install.sh: loads mods/%s/opencode.\nexport { default } from '"'"'../mods/%s/index.ts'"'"'\n' "$n" "$n" > "$entry"
      fi
      echo "  mod copied: $n -> $dest (entry $entry; TUI: list $dest/tui.tsx under \"plugin\" in $dir/tui.json)"
    else
      echo "  mod copied: $n -> $dest (add a marketplace entry for it, then restart Codex)"
    fi
  done
}

# Codex has no disable-model-invocation; its per-skill switch is
# agents/openai.yaml `policy: allow_implicit_invocation: false` (its skills
# docs, read 2026-11-12). Each copy whose source sets the key gets that file,
# so a hand-invoked skill stays hand-invoked once the key is stripped.
codex_skill_policy() { # $1 the Codex skills target
  local d name
  for d in skills/*; do
    name=$(basename "$d")
    [ -f "$d/SKILL.md" ] && [ -d "$1/$name" ] && [ ! -L "$1/$name" ] || continue
    grep -q '^disable-model-invocation:[[:space:]]*true' "$d/SKILL.md" || continue
    mkdir -p "$1/$name/agents"
    printf '# Written by ai-toolbox scripts/install.sh from disable-model-invocation: true.\npolicy:\n  allow_implicit_invocation: false\n' \
      > "$1/$name/agents/openai.yaml"
    echo "  skill policy: $name -> codex (agents/openai.yaml, hand-invoked only)"
  done
}

skill_version() { # the frontmatter version of a SKILL.md, quotes stripped
  awk '/^[[:space:]]*version:/ { v = $2; gsub(/["\047\r]/, "", v); print v; exit }' "$1"
}

# Clients this script can deploy skills to. tests/validate.sh reads these
# names from here and requires configs/<name>/README.md for each, so the
# names must match the configs/ directory names exactly.
#
# A fourth column (agents target) rather than a second table: the gate's
# parse anchors on the FIRST field (`grep -oE '^[a-z0-9_-]+\|'`), so extra
# columns are invisible to it, and the loop below reads fields positionally
# with `IFS='|' read`. Both verified before choosing (TASK-0040). A second
# table would have introduced a second list of client names that could
# disagree with this one — the defect the config-pairing check exists to
# prevent, reintroduced one level up.
#
# The agents directory names are TASK-0036's OBSERVED values, not the
# documented ones: OpenCode discovers both `agents/` (documented) and
# `agent/` (undocumented), and this repo writes the documented plural.
# name|skills target dir|parent dir that must already exist|agents target dir
CLIENTS="
claude-code|${HOME}/.claude/skills|${HOME}/.claude|${HOME}/.claude/agents
opencode|${HOME}/.config/opencode/skills|${HOME}/.config/opencode|${HOME}/.config/opencode/agents
codex|${HOME}/.agents/skills|${HOME}/.codex|${HOME}/.codex/agents
"
# Bionic (LM Studio's agent-oriented workspace) is intentionally absent,
# but NOT for the reason previously recorded here. It does have an Agent
# Skills target - ~/.lmstudio/skills/ globally, <project>/.agents/skills/
# per project - documented in Bionic's own bundled skill-management
# SKILL.md. The earlier claim rested on ~/.lmstudio/hub/skills/, which is a
# hub cache, sibling to hub/models and hub/presets (ADR-0020 corrects this).
#
# It stays out of THIS TABLE because every row here is a global target under
# $HOME, and Bionic's writable target is per-project. B-018 was closed by
# TASK-0072: the project half is now deployed by --bionic-project DIR,
# handled after the loop below, and the global half stays manual because it
# is approval-gated. The full reasoning is at that block, not here, so there
# is one owner of it. See configs/lm-studio-bionic/README.md.

if [ "$STATUS" -eq 1 ]; then
  while IFS='|' read -r client target parent _; do
    [ -n "$client" ] || continue
    if [ ! -d "$parent" ]; then
      echo "$client: not installed ($parent absent)"
      continue
    fi
    for d in skills/*; do
      name=$(basename "$d")
      case "$name" in _template*) continue ;; esac
      [ -f "$d/SKILL.md" ] || continue
      dest="$target/$name" want=$(skill_version "$d/SKILL.md")
      if [ -L "$dest" ] && [ "$(cd "$dest" 2>/dev/null && pwd -P)" = "$(cd "$d" && pwd -P)" ]; then
        state="linked" have="$want"
      elif [ -L "$dest" ]; then
        state="linked elsewhere: $(readlink "$dest")"
        have=$(skill_version "$dest/SKILL.md" 2>/dev/null || true)
      elif [ -f "$dest/SKILL.md" ]; then
        state="COPY" have=$(skill_version "$dest/SKILL.md")
      else
        state="absent" have=""
      fi
      flag=""
      if ! is_selected "$name"; then
        state="$state (not selected)"
      elif [ "$have" != "$want" ]; then
        flag="  STALE"
      fi
      printf '%-12s %-18s %-8s (repo %s) %s%s\n' \
        "$client" "$name" "${have:--}" "$want" "$state" "$flag"
    done
    if [ "$client" = "claude-code" ] && [ "$MOD_NAMES" != " " ]; then
      plugin_dirs "$parent/settings.json" status
    fi
    if [ "$client" = "claude-code" ]; then worktree_hooks status; claude_permissions status; fi
    if [ "$client" = opencode ]; then mod_ports opencode "$parent" status; fi
    if [ "$client" = codex ]; then mod_ports codex "$parent" status; codex_hooks status; fi
  done <<EOF
$CLIENTS
EOF
  exit 0
fi

# Activate the tracked pre-commit hook (ADR-0007). Hooks live in
# .githooks/ rather than .git/hooks/ so they are version-controlled and
# survive a fresh clone; core.hooksPath is the one-line activation.
# Idempotent: only reports when it actually changes something.
if [ -d .githooks ] && git rev-parse --git-dir >/dev/null 2>&1; then
  current=$(git config --get core.hooksPath || true)
  if [ "$current" = ".githooks" ]; then
    : # already active, stay quiet
  else
    git config core.hooksPath .githooks
    echo "git hooks activated: core.hooksPath=.githooks (was ${current:-unset})"
  fi

  # Warn if the hook's mode *as git records it* is not executable
  # (TASK-0014). tests/validate.sh fails on this authoritatively; the
  # warning exists here because this is the first script a fresh clone
  # runs, and on a core.filemode=false checkout the problem is invisible
  # locally — the hook runs fine here while being silently ignored by any
  # machine that honours the executable bit. Advisory only: never exits
  # non-zero (skill deployment is unrelated) and never mutates the index.
  hook_mode=$(git ls-files -s .githooks/pre-commit 2>/dev/null | awk '{print $1}')
  if [ -n "$hook_mode" ] && [ "$hook_mode" != "100755" ]; then
    echo "  WARNING: .githooks/pre-commit is recorded in git as $hook_mode, not 100755."
    echo "           The commit gate will be silently skipped on any machine that"
    echo "           honours the executable bit. Fix with:"
    echo "             git update-index --chmod=+x .githooks/pre-commit"
    if [ "$(git config --get core.filemode || true)" = "false" ]; then
      echo "           NOTE: core.filemode=false on this checkout, so 'chmod +x' alone"
      echo "           will NOT fix this — git ignores the filesystem bit here. Use the"
      echo "           git update-index command above. See docs/operations/runbook.md."
    fi
  fi
fi

deployed_any=0
while IFS='|' read -r client target parent agents_target; do
  [ -n "$client" ] || continue
  case "$WANT_CLIENT" in
    all) ;;
    "$client") ;;
    *) continue ;;
  esac
  if [ ! -d "$parent" ]; then
    echo "client skipped: $client (not installed: $parent absent)"
    # --unattended must not exit 0 having written nothing: the unattended
    # file is a project file and needs no ~/.claude.
    if [ "$client" = "claude-code" ] && [ "$UNATTENDED" -eq 1 ]; then
      claude_permissions write || exit 1
    fi
    continue
  fi
  deployed_any=1
  strip=""; case "$client" in opencode|codex) strip=1 ;; esac
  deploy_skills "$target" "$MODE" "$client" "$strip"
  if [ "$client" = "claude-code" ] && [ "$MOD_NAMES" != " " ]; then
    plugin_dirs "$parent/settings.json" write || exit 1
  fi
  if [ "$client" = "claude-code" ]; then worktree_hooks write || exit 1; claude_permissions write || exit 1; fi
  if [ "$client" = opencode ]; then mod_ports opencode "$parent" write; fi
  if [ "$client" = codex ]; then
    codex_skill_policy "$target"
    mod_ports codex "$parent" write
    codex_hooks write || exit 1
  fi

  # Agents are EMITTED, never linked (ADR-0018 clause 3): a per-client file's
  # content differs by definition, so it cannot be a symlink to one source.
  # $MODE deliberately does not apply here — there is no link or copy mode
  # for agents.
  #
  # NO FRESHNESS CHECK EXISTS OR MAY BE ADDED. Emission creates a copy
  # outside the repo whose currency nothing verifies; that is an accepted
  # weakness, not an oversight. ADR-0018 clause 4: "anyone who later 'fixes'
  # this by checking the deployed copy breaks every fresh clone and CI."
  # ADR-0009: "a gate that cannot pass on a clean checkout stops being run,
  # and a gate that is not run is worse than no gate, because it is still
  # trusted." The control is that this is cheap and idempotent — re-run it.
  # Skills need no such control when linked: a link cannot drift. Agents are
  # still copies. `--status` reports both cases and is no gate (TASK-0160).
  #
  # Pruning is narrow, and it is a decision, not a convenience (ADR-0026,
  # the human's, 2026-09-24): when a role in agents/ stops declaring a
  # client, emit-agents.py removes that client's file for it — only a
  # regular file whose frontmatter names that role — and prints
  # "agent pruned". A role DELETED from agents/ is still never pruned: its
  # name is no longer known here, so its agent stays live until removed by
  # hand.
  #
  # Exits non-zero if emission is REFUSED for a declared capability the
  # client cannot enforce (clause 8). That failure is intentional and must
  # not be softened to a warning.
  if [ -d agents ]; then
    mkdir -p "$agents_target"
    python3 scripts/emit-agents.py "$client" "$agents_target" ${EMIT_ONLY[@]+"${EMIT_ONLY[@]}"} || {
      echo "agent emission failed for $client" >&2
      exit 1
    }
  fi
done <<EOF
$CLIENTS
EOF


# --- Bionic: PROJECT skills only -------------------------------------------
# Deliberately outside the CLIENTS table. Every row there is a GLOBAL target
# under $HOME that the loop probes and skips when absent; Bionic's writable
# target is <project>/.agents/skills/, which has no such location — it is
# wherever the caller's project is. A row would have had to invent one, most
# likely this repo's own directory, which is not a Bionic project. So the
# caller names it, because the caller is the only honest source of that fact.
#
# Keeping it out of that table also keeps it out of tests/validate.sh's
# client-pairing parse, which reads the first field of each line in the
# CLIENTS block. (configs/lm-studio-bionic/README.md exists anyway.)
#
# THE GLOBAL TARGET IS NOT AUTOMATED, AND THAT IS THE DECISION, NOT A GAP.
# ~/.lmstudio/skills/ is approval-gated by the vendor: Bionic's own bundled
# skill-management/SKILL.md:31 says "DO NOT edit global skills directly",
# routing installs through a skill.install tool call that PROMPTS THE USER.
# This script is non-interactive and idempotent, so it cannot drive that
# gate — and a script that wrote the path directly would be working around a
# vendor control rather than supporting the client. Do not "finish" this by
# adding the global path. See B-018 and configs/lm-studio-bionic/README.md.
case "$WANT_CLIENT" in
  all|lm-studio-bionic)
    if [ -n "$BIONIC_PROJECT" ]; then
      if [ ! -d "$BIONIC_PROJECT" ]; then
        echo "--bionic-project: not a directory: $BIONIC_PROJECT" >&2
        echo "  Name an existing project. This script creates .agents/skills/ inside it," >&2
        echo "  never the project itself." >&2
        exit 2
      fi
      deployed_any=1
      deploy_skills "$BIONIC_PROJECT/.agents/skills" "$MODE" "lm-studio-bionic (project)"
      # No agent emission: ADR-0020 found no user-authored agent-role
      # directory in Bionic, so there is no surface to emit into. Stated
      # rather than left as a silent absence.
      echo "  note: no agent roles emitted for Bionic — it has no user-authored"
      echo "        agent-role directory (ADR-0020). Skills only."
    elif [ "$WANT_CLIENT" = "lm-studio-bionic" ]; then
      echo "lm-studio-bionic requires --bionic-project DIR." >&2
      echo "  Its PROJECT skills target is DIR/.agents/skills/, which is writable." >&2
      echo "  Its GLOBAL target (~/.lmstudio/skills/) is deliberately never written" >&2
      echo "  by this script: the vendor routes global installs through an" >&2
      echo "  approval-gated skill.install tool call (\"DO NOT edit global skills" >&2
      echo "  directly\"), which a non-interactive installer cannot drive." >&2
      echo "  Install those by hand — see configs/lm-studio-bionic/README.md." >&2
      exit 2
    fi
    ;;
esac

if [ "$deployed_any" -eq 0 ]; then
  echo "no matching client for --client '$WANT_CLIENT'" >&2
  exit 2
fi

any_server=0
for n in $SERVER_NAMES; do is_selected "$n" && any_server=1; done
[ "$any_server" -eq 1 ] || exit 0
echo
echo "Register MCP servers (adjust commands per client):"
for d in mcp-servers/*/; do
  d="${d%/}"
  name=$(basename "$d")
  case "$name" in _template*) continue ;; esac
  is_selected "$name" || continue
  if [ -f "$d/pyproject.toml" ]; then
    # cwd-independent, so the printed line is also what a client config needs
    # (TASK-0088; the same form tests/smoke-mcp.sh launches).
    echo "  uv --directory \"$PWD/$d\" run $name"
  elif [ -f "$d/server.json" ]; then
    # External server (ADR-0005): print the real launch command and the
    # environment it needs, straight from the manifest.
    python3 - "$d/server.json" <<'PY'
import json, shlex, sys
m = json.load(open(sys.argv[1]))
print("  " + " ".join(shlex.quote(a) for a in m["launch"]["command"])
      + "   # %s (%s, transport=%s)" % (m["name"],
                                        m["upstream"]["package"],
                                        m["launch"]["transport"]))
req = [k for k, v in m.get("environment", {}).items() if v.get("required")]
if req:
    print("      requires env: " + ", ".join(sorted(req)))
for p in m.get("preconditions", []):
    print("      precondition: " + p)
if m.get("capabilities", {}).get("destructive"):
    print("      WARNING: exposes destructive tools - see "
          + m.get("authorization", {}).get("task", "the task file"))
PY
  fi
done

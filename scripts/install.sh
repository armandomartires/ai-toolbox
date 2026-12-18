#!/usr/bin/env bash
# Deploy skills to agent clients, emit agent roles, list mods for Claude
# Code, and print MCP registration commands.
#
# Usage: install.sh [link|copy] [--client claude-code|opencode|codex|pi|lm-studio-bionic|all]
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
# which Codex runs only once the person trusts it; configs/codex/session-hooks.json
# (project-workflow's session adapter, S020.T008) into the user's
# ~/.codex/hooks.json, for every project.
#
# Pi (S019.T059, ADR-0077). A client row for skills and the session adapter
# only: skills go to ~/.agents/skills/, the Agent Skills folder Pi reads and
# the Codex row's target (stripped copies, the same files, so Pi never sees a
# name twice), no agents are emitted, and one global extension entry in
# ~/.pi/agent/extensions/ loads project-workflow's adapters/pi/session-model.ts.
# No mods port and no MCP target.
#
# Worktree hooks (TASK-0261, ADR-0023). The claude-code step also merges
# configs/claude-code/settings.hooks.json (WorktreeCreate and WorktreeRemove,
# which put Claude Code's worktrees beside the repo, not inside it, and the
# PreToolUse push-delete guard, S019.T037) into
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
# Mods (TASK-0222, reversed by ADR-0072). Mods load from the organization
# library (<name>@claudeai-organization-library), not from this checkout. The
# claude-code step adds nothing to CLAUDE_CODE_PLUGIN_DIRS, an `env` entry of
# ~/.claude/settings.json, and removes the entries that are this checkout's
# mods/<name>/claude (any mod, selected or not, in WSL or Windows form). Every
# other entry keeps its place; CLAUDE_CODE_PLUGIN_DIR_WATCH stays while an
# entry remains, and both keys go when none does. A file with nothing of ours
# is not rewritten; one that does not parse is never written (the run fails).
# Only mods currently under mods/ are matched: the entry of a deleted or
# renamed mod is left, to remove by hand. Run from a linked worktree, the main
# checkout's mod folders are matched too (settings name the main one's paths).
# A session that develops a mod loads a copy with scripts/dev-mods.py.
# Except on WSL: the organization library does not reach a WSL session (seen
# 2026-12-13, S019.T033), so there the step lists the MAIN checkout's selected
# mods instead, as before ADR-0072, and keeps the watch on; a worktree's or an
# unselected mod's entry goes. INSTALL_SH_WSL=1 or 0 overrides the detection
# (/proc/version naming Microsoft, or WSL_DISTRO_NAME set); tests pin it.
# Run it once on each host (Windows, WSL, an SSH machine), as each has its own
# settings file. --status names a leftover entry as one to remove.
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
      [ -f "$dest/.ai-toolbox-copy" ] || echo "  NOTICE: replacing pre-existing directory $dest (repo owns skill '$name')"
      rm -rf "$dest"
    fi
    # A client that rejects unknown keys gets a COPY with the Claude-only
    # keys removed (TASK-0274, ADR-0060); a link would hand it the source.
    smode="$mode"
    if [ -n "$strip" ] && has_claude_keys "$d/SKILL.md"; then smode=copy; fi
    case "$smode" in
      link) make_link "$(pwd)/$d" "$dest" ;;
      copy) cp -r "$d" "$dest"; : > "$dest/.ai-toolbox-copy" ;;
    esac
    if [ "$smode" = copy ] && [ -n "$strip" ] && has_claude_keys "$d/SKILL.md"; then
      strip_claude_keys "$d/SKILL.md" > "$dest/SKILL.md.tmp" && mv "$dest/SKILL.md.tmp" "$dest/SKILL.md"
      echo "skill deployed: $name -> $label (copy, Claude-only keys stripped)"
    else
      echo "skill deployed: $name -> $label ($smode)"
    fi
  done
}

# Remove this checkout's (and, from a linked worktree, the main checkout's)
# mods from a Claude Code settings.json's CLAUDE_CODE_PLUGIN_DIRS (TASK-0222, reversed by ADR-0072). $1 is the settings
# file, $2 is `write` or `status`. Mods load from the organization library;
# `write` adds none and removes the entries this checkout's mods/<name>/claude
# folders wrote before, in either path form. Python, because the file is JSON:
# a sed edit of it is how a hand fix wrote invalid escapes on 2026-11-04.
plugin_dirs() {
  local settings="$1" action="$2" sep=":" n p q root specs="" roots gc main wsl=0
  [ "$WINDOWS_LINKS" -eq 1 ] && sep=";"
  # This checkout, and the main checkout when this is a linked worktree: the
  # settings name the main one's paths, which no run from a worktree matches
  # otherwise. The main checkout is the parent of git's common dir.
  roots="$(pwd)"; main="$(pwd)"
  # WSL gets no organization library mods (S019.T033): there the checkout's mods are listed.
  case "${INSTALL_SH_WSL:-}" in
    1) wsl=1 ;;
    0) wsl=0 ;;
    *) if [ "$WINDOWS_LINKS" -eq 0 ] && { [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null; }; then wsl=1; fi ;;
  esac
  gc="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  # A git before 2.31 may echo the unknown flag instead of failing: keep only one absolute line.
  case "$gc" in *$'\n'*|--*) gc="" ;; esac
  if [ -z "$gc" ]; then   # older git: no --path-format
    gc="$(git rev-parse --git-common-dir 2>/dev/null || true)"
    case "$gc" in ""|/*|[A-Za-z]:*) ;; *) gc="$(pwd)/$gc" ;; esac
  fi
  if [ -n "$gc" ] && [ "$(basename "$gc")" = ".git" ]; then
    root="$(cd "$(dirname "$gc")" 2>/dev/null && pwd || true)"
    [ -n "$root" ] && [ "$root" != "$(pwd)" ] && roots="$roots"$'\n'"$root" && main="$root"
  fi
  while IFS= read -r root; do
    for n in $MOD_NAMES; do
      p="$root/mods/$n/claude"
      # The other path form of the same folder, where this host can give it.
      if [ "$WINDOWS_LINKS" -eq 1 ]; then
        q="$p"; p="$(cygpath -w "$p")"
      else
        q="$(wslpath -w "$p" 2>/dev/null || true)"
      fi
      specs="$specs$n|$p|$q"$'\n'
    done
  done <<< "$roots"
  # On WSL, the main checkout's selected mods are the ones listed.
  local want=""
  if [ "$wsl" -eq 1 ]; then
    for n in $MOD_NAMES; do is_selected "$n" && want="$want$n|$main/mods/$n/claude"$'\n'; done
  fi
  PLUGIN_DIRS_WSL="$wsl" PLUGIN_DIRS_WANT="$want" PLUGIN_DIRS_SPECS="$specs" python3 - "$settings" "$action" "$sep" <<'PYMERGE'
import json, os, sys
settings, action, sep = sys.argv[1:4]
KEY, WATCH = "CLAUDE_CODE_PLUGIN_DIRS", "CLAUDE_CODE_PLUGIN_DIR_WATCH"
mods = []  # (name, [this checkout's folder in each path form])
for line in os.environ["PLUGIN_DIRS_SPECS"].splitlines():
    if line:
        n, *forms = line.split("|")
        mods.append((n, [f for f in forms if f]))


def norm(p):
    return os.path.normcase(os.path.normpath(p.strip().replace("\\", "/")))


def mod_of(e):
    # The mod whose folder in this checkout the entry names; None for any
    # other entry, which is never ours to change. A folder from before the
    # mods/<name>/claude layout (mods/<name>) counts too.
    for n, forms in mods:
        for f in forms:
            if norm(e) in (norm(f), norm(os.path.dirname(f.replace("\\", "/")))):
                return n
    return None


data = {}
if os.path.exists(settings):
    try:
        with open(settings, encoding="utf-8") as f:
            text = f.read()
        data = json.loads(text) if text.strip() else {}
    except ValueError as e:
        print("ERROR: %s does not parse as JSON (%s); %s."
              % (settings, e, "its mod list could not be read" if action == "status"
                 else "its mod list was not written"), file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict):
        print("ERROR: %s is not a JSON object; %s."
              % (settings, "its mod list could not be read" if action == "status"
                 else "its mod list was not written"), file=sys.stderr)
        sys.exit(1)
env = data.get("env") if isinstance(data.get("env"), dict) else {}
current = [e for e in str(env.get(KEY, "")).split(sep) if e.strip()]
left = [(mod_of(e), e) for e in current if mod_of(e)]
WSL = os.environ.get("PLUGIN_DIRS_WSL") == "1"
want = [tuple(line.split("|", 1)) for line in os.environ.get("PLUGIN_DIRS_WANT", "").splitlines() if line]

if WSL:
    # A WSL session gets no organization library mods (S019.T033): the main
    # checkout's selected mods are listed, every other entry of ours goes.
    wanted = {norm(p) for _, p in want}
    if action == "status":
        for n, p in want:
            here = any(norm(e) == norm(p) for e in current)
            print("%-12s %-18s %s%s" % ("claude-code", "mod:" + n, "listed in %s: %s" % (KEY, p) if here else "absent",
                                        "" if here else "  MISSING (WSL loads the checkout's mods; run install.sh)"))
        for n, e in left:
            if norm(e) not in wanted:
                print("%-12s %-18s listed in %s: %s  REMOVE (not the main checkout's selected mod; run install.sh)"
                      % ("claude-code", "mod:" + n, KEY, e.strip()))
        sys.exit(0)
    kept = [e for e in current if not mod_of(e)]
    value = sep.join(dict.fromkeys(kept + [p for _, p in want]))
    new_env = dict(env)
    if value:
        new_env[KEY] = value
        new_env.setdefault(WATCH, "1")
    else:
        new_env.pop(KEY, None)
        new_env.pop(WATCH, None)
    if new_env == env:
        sys.exit(0)             # already as wanted: the file is not rewritten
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
    if want:
        print("mods listed: %s -> claude-code (%s in %s; WSL gets no organization library mods, S019.T033; from the next session)"
              % (", ".join(n for n, _ in want), KEY, settings))
    sys.exit(0)

if action == "status":
    if not left:
        print("%-12s %-18s %s" % ("claude-code", "mods", "load from the organization library; none listed in " + KEY))
    for n, e in left:
        print("%-12s %-18s listed in %s: %s  REMOVE (mods load from the organization library; run install.sh)"
              % ("claude-code", "mod:" + n, KEY, e.strip()))
    sys.exit(0)

kept = [e for e in current if not mod_of(e)]
if not left:
    sys.exit(0)                 # nothing of ours: the file is not rewritten
new_env = dict(env)
if kept:
    new_env[KEY] = sep.join(kept)   # WATCH stays while an entry remains
else:
    new_env.pop(KEY, None)
    new_env.pop(WATCH, None)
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
print("mods unlisted: %s -> claude-code (removed from %s in %s; they load from the organization library, ADR-0072)"
      % (", ".join(n for n, _ in left), KEY, settings))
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

# Codex's session adapter (S020.T008, ADR-0073 clause 6): project-workflow's
# session hooks, merged into the USER's ~/.codex/hooks.json so every project
# gets them; they are silent outside a repository with the .ai/ layer. Codex
# sends Claude Code's hook input (cwd, session_id, source, tool_input.command;
# the shell tool matches as Bash), so the Claude Code adapter's scripts run
# unchanged. SessionEnd's budget is at most 3 s. Codex runs a changed hook
# only once the person trusts it (/hooks). $2 is the Codex skills target.
codex_session_hooks() {
  hooks_merge "$1" codex configs/codex/session-hooks.json "${HOME}/.codex/hooks.json" \
    "session adapter" hooks:session "$2"
}

# Claude Code's session adapter (S019.T038): the same hooks as the
# ai-toolbox-skills plugin's, merged into the USER's ~/.claude/settings.json so
# every project on this host gets them, running the installed skill's adapter
# ($2, the Claude Code skills target). The plugin is the other way to get
# them; a host that also enables it runs each hook twice (README).
claude_session_hooks() {
  hooks_merge "$1" claude-code configs/claude-code/session-hooks.json "${HOME}/.claude/settings.json" \
    "session adapter" hooks:session "$2"
}

# Merge a hooks fragment into a project hooks file. $1 write or status, $2 the
# client, $3 the fragment, $4 the file under this checkout, $5 and $6 labels.
hooks_merge() {
  local action="$1" client="$2" frag="$3" file="$4" what="$5" tag="$6" skills="${7:-}"
  [ -f "$frag" ] || return 0
  # $file is the checkout's (relative) or the user's (absolute, S020.T008).
  case "$file" in /*) ;; *) file="$(pwd)/$file" ;; esac
  # --status must not create anything; only the write path makes the directory.
  if [ "$action" = write ]; then mkdir -p "$(dirname "$file")" || return 1; fi
  # The script path in the form git prints on this host (C:/... on Git Bash,
  # which bash.exe reads; /... elsewhere); the bash.exe path in cmd's own.
  local root gitwin=; root=$(pwd -W 2>/dev/null || pwd -P)
  if command -v cygpath >/dev/null 2>&1; then
    gitwin="$(cygpath -w / | sed 's#\\$##')\\bin\\bash.exe"   # C:\Program Files\Git\bin\bash.exe, as cmd.exe wants it
  fi
  python3 - "$file" "$frag" "$action" "$root" "$gitwin" "$client" "$what" "$tag" "$skills" <<'PYHOOKS'
import json, os, re, sys
settings, frag, action, root, gitwin, client, what, tag, skills = sys.argv[1:10]
with open(frag, encoding="utf-8") as f:
    want = json.loads(f.read().replace("$CLAUDE_PROJECT_DIR", root)
                      .replace("$PROJECT_ROOT", root)
                      .replace("$SKILLS_DIR", skills))["hooks"]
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


# Rules an earlier fragment wrote and a later one dropped: removed from the
# target, so a re-install does not keep them. `Bash(git push * :*)` never meant
# what it said (a trailing `:*` is Claude Code's legacy wildcard); the
# push-delete guard hook replaced it (S019.T037).
RETIRED = {"deny": ["Bash(git push * :*)"]}


def retire(d):
    p = d.get("permissions")
    if not isinstance(p, dict):
        return d
    p2 = dict(p)
    for key, gone in RETIRED.items():
        if isinstance(p2.get(key), list):
            p2[key] = [x for x in p2[key] if x not in gone]
    out = dict(d)
    out["permissions"] = p2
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
new = retire(data)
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

# project-workflow's OpenCode session plugin (S020.T009, ADR-0073 clause 6):
# a one-line entry in <opencode>/plugins/ re-exporting the installed skill's
# adapters/opencode/session-model.ts, so every project gets it (it is silent
# outside a repository with the .ai/ layer). Written only while that skill is
# installed for OpenCode, removed when it is not; a file this repo did not
# write is left alone. $1 write|status, $2 the skills target, $3 the parent.
opencode_session_plugin() {
  local entry="$3/plugins/project-workflow-session.ts"
  local src="$2/project-workflow/adapters/opencode/session-model.ts"
  local body="// Written by ai-toolbox scripts/install.sh: project-workflow's session plugin (S020.T009).
export { default } from '../skills/project-workflow/adapters/opencode/session-model.ts'"
  if [ "$1" = status ]; then
    if [ -f "$entry" ] && [ "$(cat "$entry")" = "$body" ]; then s="present in $entry"
    elif [ -e "$entry" ]; then s="NOT ours: $entry"
    elif [ -f "$src" ]; then s="MISSING ($entry)"; else return 0; fi
    printf '%-12s %-18s %s\n' opencode session-plugin "$s"
    return 0
  fi
  if [ -e "$entry" ] && ! grep -q '^// Written by ai-toolbox' "$entry"; then
    echo "  session plugin: $entry was not written by this repo; left in place"
  elif [ -f "$src" ]; then
    if [ ! -f "$entry" ] || [ "$(cat "$entry")" != "$body" ]; then
      mkdir -p "$(dirname "$entry")" && printf '%s\n' "$body" > "$entry"
      echo "  session plugin written: $entry (from the next OpenCode start)"
    fi
  elif [ -f "$entry" ]; then
    rm -f "$entry" && echo "  session plugin removed: $entry (project-workflow is not installed for OpenCode)"
  fi
}

# project-workflow's Pi session extension (S019.T059, ADR-0077): an entry in
# ~/.pi/agent/extensions/ (global, so no project trust is needed) re-exporting
# the installed skill's adapters/pi/session-model.ts by its absolute path.
# Written only while project-workflow is selected and installed under the
# shared Agent Skills folder, removed when it is not; a file this repo did not
# write is left alone. $1 write|status, $2 the skills target, $3 the parent.
pi_session_extension() {
  local entry="$3/extensions/project-workflow-session.ts"
  local src="$2/project-workflow/adapters/pi/session-model.ts"
  local body="// Written by ai-toolbox scripts/install.sh: project-workflow's Pi session extension (S019.T059).
export { default } from '$src'"
  if [ "$1" = status ]; then
    if [ -f "$entry" ] && [ "$(cat "$entry")" = "$body" ]; then s="present in $entry"
    elif [ -e "$entry" ]; then s="NOT ours: $entry"
    elif [ -f "$src" ]; then s="MISSING ($entry)"; else return 0; fi
    printf '%-12s %-18s %s\n' pi session-extension "$s"
    return 0
  fi
  if [ -e "$entry" ] && ! grep -q '^// Written by ai-toolbox' "$entry"; then
    echo "  session extension: $entry was not written by this repo; left in place"
  elif [ -f "$src" ] && is_selected project-workflow; then
    if [ ! -f "$entry" ] || [ "$(cat "$entry")" != "$body" ]; then
      mkdir -p "$(dirname "$entry")" && printf '%s\n' "$body" > "$entry"
      echo "  session extension written: $entry (from the next Pi start)"
    fi
  elif [ -f "$entry" ]; then
    rm -f "$entry" && echo "  session extension removed: $entry (project-workflow is not installed for Pi)"
  fi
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
# (`-`: the client takes no agents; pi shares codex's skills target, ADR-0077)
CLIENTS="
claude-code|${HOME}/.claude/skills|${HOME}/.claude|${HOME}/.claude/agents
opencode|${HOME}/.config/opencode/skills|${HOME}/.config/opencode|${HOME}/.config/opencode/agents
codex|${HOME}/.agents/skills|${HOME}/.codex|${HOME}/.codex/agents
pi|${HOME}/.agents/skills|${HOME}/.pi/agent|-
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
    if [ "$client" = "claude-code" ]; then worktree_hooks status; claude_session_hooks status "$target"; claude_permissions status; fi
    if [ "$client" = opencode ]; then mod_ports opencode "$parent" status; opencode_session_plugin status "$target" "$parent"; fi
    if [ "$client" = codex ]; then mod_ports codex "$parent" status; codex_hooks status; codex_session_hooks status "$target"; fi
    if [ "$client" = pi ]; then pi_session_extension status "$target" "$parent"; fi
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
DEPLOYED_TARGETS=""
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
  strip=""; case "$client" in opencode|codex|pi) strip=1 ;; esac
  # Rows may share a skills target (pi and codex: ~/.agents/skills, ADR-0077):
  # deploy it once per run, so the second row does not replace the first's copies.
  case " $DEPLOYED_TARGETS " in
    *" $target "*) echo "skills already deployed to $target this run ($client shares it)" ;;
    *) deploy_skills "$target" "$MODE" "$client" "$strip"; DEPLOYED_TARGETS="$DEPLOYED_TARGETS $target" ;;
  esac
  if [ "$client" = "claude-code" ] && [ "$MOD_NAMES" != " " ]; then
    plugin_dirs "$parent/settings.json" write || exit 1
  fi
  if [ "$client" = "claude-code" ]; then
    worktree_hooks write || exit 1
    claude_session_hooks write "$target" || exit 1
    claude_permissions write || exit 1
  fi
  if [ "$client" = opencode ]; then mod_ports opencode "$parent" write; opencode_session_plugin write "$target" "$parent"; fi
  if [ "$client" = codex ]; then
    codex_skill_policy "$target"
    mod_ports codex "$parent" write
    codex_hooks write || exit 1
    codex_session_hooks write "$target" || exit 1
  fi
  if [ "$client" = pi ]; then
    # The shared folder holds stripped copies: keep Codex's hand-invoked switch (harmless to Pi).
    codex_skill_policy "$target"
    pi_session_extension write "$target" "$parent"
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
  if [ -d agents ] && [ "$agents_target" != "-" ]; then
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

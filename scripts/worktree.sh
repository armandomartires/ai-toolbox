#!/usr/bin/env bash
# ai-toolbox's entry to project-workflow's worktree.sh, the one owner
# (S020.T003, ADR-0073): one worktree per agent session, beside the repository,
# on agent/<S###.T###>. Usage and the reasons: that script's header, or
#   scripts/worktree.sh --help
#
# Kept here so this repository's commands, hooks and runbook keep their path.
# It acts on this checkout's repository (-C), from whichever folder of it it
# is run; a relative `remove <path>` is still the caller's. Landing here is a
# rebase onto origin/master and `git push origin HEAD:master` with
# vgit_origin; GitLab mirrors it to github (ADR-0023, ADR-0028; runbook).
here="$(cd "$(dirname "$0")/.." && pwd)"
exec bash "$here/skills/project-workflow/scripts/worktree.sh" -C "$here" "$@"

#!/usr/bin/env bash
# update-templates.sh — bring a project's copied project-workflow templates up
# to this release, three-way, never overwriting a local change (ADR-0075).
#
# Usage: update-templates.sh --into REPO (--check | --write [--accept PATH]... | --record)
#        update-templates.sh --verify-hashes | --record-hashes
#
# Managed files only: <root>/00.CONVENTIONS.md, <root>/reference/ and the empty
# templates (tasks|reviews|sessions/0000_TEMPLATE.md, decisions/ADR-0000-
# TEMPLATE.md). Each is compared as base (its hash in <root>/.templates.lock),
# local (the project's file) and new (this release's template):
#   local = new                 current
#   local = base, new differs   behind: --write updates it and its lock line
#   local differs, new = base   a local change, kept
#   both differ                 a conflict: --write writes <file>.new beside it
#                               and exits 1; merge it by hand, then
#                               --write --accept <path> records the merge
#   no lock line                adopted: a hash some release had is unedited
#                               (scripts/template-hashes.txt), else a conflict
# A reference/ file the project lacks is added (the convention's detail lives
# there); an empty template only where its folder already holds one, so a forge
# project gets no tasks/ or reviews/.
# It never deletes a file and never touches a project-owned one (20.PLAN.md,
# 30.ROADMAP.md, 35.AD_HOC_TASKS.md, every filled artifact). <root> comes from
# .ai-layout.json (default .ai). --check writes nothing. --record (the
# scaffolds' step) only adds lock lines for managed files equal to the release.
#
# Exit: 0 current (local changes included); 1 something behind, to add, to
# record or in conflict (--write: a conflict remains); 2 refused (no planning
# root); 64 usage. --verify-hashes: 0 when template-hashes.txt holds every
# managed template's current hash; --record-hashes adds them (a release step).
# UPDATE_TEMPLATES_SRC and UPDATE_TEMPLATES_HASHES override the release's
# templates/ and hash list (tests).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$HERE/update_templates.py" "$@"

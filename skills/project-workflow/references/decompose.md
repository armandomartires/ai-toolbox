# Decomposing an accepted design brief

An accepted design brief (`docs/design/<slug>-brief.md`, schema
`schemas/design.md`, `ADR-0069` in ai-toolbox) says what to build and why.
Decomposition turns it into the `.ai/` artifacts that say what to do next:
one ADR per commitment, task briefs that trace to the acceptance criteria, a
roadmap row, and ad-hoc entries for what the brief left unsettled. It writes
nothing the brief already says: every artifact links to the brief section and
never restates it.

`loops/design-brief/` ends at the lock and writes nothing in `.ai/`; this step
is where the `.ai/` writing starts. `loops/project-build/` then reads a task
brief.

## Preconditions

Any failure **stops** the step; nothing is generated.

1. `scripts/check-artifact.sh <brief> --kind design` passes.
2. The brief's `status` is `accepted`.
3. `git log -1 -- <brief>` shows the lock commit: the latest commit touching
   the brief is the one that set `status: accepted` with `accepted_by` and
   `accepted_on` filled (`git show <hash>:<brief>`). A brief never committed
   is not locked, whatever its fields say.
4. The working tree is clean.
5. No other brief supersedes it: no file under `docs/design/` has
   `supersedes: <this brief's path>`. A superseded brief is decomposed
   through its successor.

The two legacy locked briefs (design-v1) have no AC ids and cannot be
decomposed; they change only through a superseding brief (`ADR-0069`).

## What to generate

The human names the sprint and the decomposition's own task id before
anything is written; never choose either. The decomposition is itself a task
(`--kind task`) whose Goal names the brief; its commit carries that id.

1. **One ADR per commitment.** For each `C#` row of `### Load-bearing
   commitments`: `scripts/new-artifact.sh --kind adr --name <slug> --title
   "<decision-shaped title>" --sprint <S###.T###_Name> --date <today> --out
   <root>/decisions/ADR-NNNN-<slug>.md` (`--filename --kind adr --name <slug>`
   prints the next free number). Status `proposed`; an agent's text is not the human's
   acceptance. **Decision** is one sentence naming the commitment and linking
   the brief's section. Context, alternatives and consequences point at the
   brief's Rejected alternatives and Accepted costs and add nothing.
2. **Task briefs.** `--kind task --id S###.T###_Name --sprint <sprint>`.
   Each criterion of a task's `## Acceptance criteria` **ends with `(AC-n)`**,
   the id of the brief criterion it delivers (`(AC-1, AC-3)` for several; write
   each id, ranges are not supported). Only that trailing parenthetical counts
   to `check-trace.py`, which joins indented continuation lines into the
   criterion; an id elsewhere in the line does not. Every
   `must` AC is cited by some task. A `should` or `later` AC is either cited
   by a task or listed in `30.ROADMAP.md` (see 3); none is silently dropped.
   Respect the brief's Phasing: a phase is a task or a sprint, never merged
   with the next. A task's Inputs row names the brief, which is also what lets
   `check-trace.py` find it in a directory.
3. **The roadmap.** One sprint row in `30.ROADMAP.md`, in the file's existing
   format (it has no schema; the sprint's theme is one sentence linking the
   brief). A `should`/`later` AC no task takes goes under "Next up" or
   "Explicitly deferred" with its `AC-n` and the reason; add the section as
   `templates/30.ROADMAP.md` shows if the file lacks it.
4. **Ad-hoc entries.** One `--kind adhoc` entry in `35.AD_HOC_TASKS.md`
   per **open question** of the brief and per **unverified assumption** of its
   Assumptions table. Title it `Open question:` or `Unverified assumption:`
   and say it is unverified; this is the one case `schemas/adhoc.md` allows
   for something not observed. Respect the `Unexercised:` cap of the
   conventions; an open question that is really a capability nobody ran is not
   exempt from it.

## Then

1. `scripts/check-artifact.sh` on every generated ADR and task brief
   (`--kind adr`, `--kind task`); the ad-hoc entries are pasted under *Open*,
   and the project's own backlog check runs if it has one.
2. `scripts/check-trace.py <brief> <tasks-dir-or-files…>`: it fails a task
   criterion citing an AC id the brief does not define, and a `must` AC no
   task cites. Fix the tasks, never the brief; an AC the tasks cannot
   satisfy is a finding about the brief, which is re-opened as a new brief
   with `supersedes:`, not edited.
3. Present the whole set to the human: the ADRs, the tasks with the AC each
   cites, the roadmap row, the queued entries. Their yes is the acceptance; a
   passing check is not.
4. Commit under the decomposition's own task id, one commit, subject
   `<Imperative summary> (S###.T###)`.
5. Rebuild the dashboard if the project keeps one (*The dashboard*).

## What this step does not do

- It never edits the brief. A change is a new brief with `supersedes:`.
- It never accepts an ADR; they are `proposed` until the human accepts them.
- It never starts implementation: that is `loops/project-build/`, one task
  brief at a time.

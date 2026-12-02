---
name: design-flow
description: "Choose between design approaches and write the design doc, RFC or design brief: generate genuinely distinct alternatives, critique them, converge on a proposal a human accepts. USE FOR: 'which approach should we take', 'write a design doc / RFC / design brief', 'compare these options and their trade-offs', a hard-to-reverse architecture decision, checking whether two options really differ. Wins over general architecture or brainstorming help when alternatives must be generated, critiqued and accepted by a human. DO NOT USE FOR: an ADR or task brief for a choice already made, or planning docs (project-workflow, project-migration); breaking an accepted brief into ADRs and tasks (project-workflow); implementation sequencing (loops/project-build/); UI or visual critique."
license: MIT
metadata:
  author: armando.martires
  version: "2.0.0"
---

# design-flow

The **method** for the design stage. `loops/design-brief/loop.md` owns the
*sequence* and its exit conditions; this skill owns *how* to perform the
steps that need a method. Links, never restates — a copied rule creates a
second owner that drifts.

| Loop step | Method lives in |
|-----------|-----------------|
| 1 clarify | `references/clarify-and-converge.md` |
| 2 ideate | `references/distinctness.md` |
| 3 critique | `references/critique-obligations.md` |
| 4 converge | `references/clarify-and-converge.md` + `templates/brief.md` |
| 5 reader test | `references/reader-test.md` |
| 6–7 | The loop. Sequence, not method — nothing here |

## The three things that make this work

Everything else is detail in `references/`.

1. **Alternatives differ in a load-bearing commitment** — something whose
   change would require *rewriting* rather than *adjusting*. Three variants
   of one approach are one candidate. `references/distinctness.md`.
2. **A critique states what it examined**, against eight named obligations,
   so "found nothing" is a claim with content rather than an absence of
   effort. `references/critique-obligations.md`.
3. **Convergence is not the critique running out of findings.** Step 4
   produces a *proposal*; acceptance is the human's at step 6
   (`ADR-0019` clause 1.1). A method that continues "until the critique is
   satisfied" has replaced that criterion with a model's judgement.

## The brief

Its path is `docs/design/<slug>-brief.md` (`ADR-0069`). Generate it with
`skills/project-workflow/scripts/new-artifact.sh --kind design --name <slug> --title "<title>" --out docs/design/<slug>-brief.md`
(`--filename --root .` prints the repo-relative path) when project-workflow is
installed; without it, copy the rendered `templates/brief.md` to that path. Check it with
`skills/project-workflow/scripts/check-artifact.sh <brief> --kind design`.
The lock fields (`status`, `accepted_by`, `accepted_on`, `supersedes`) start
empty, so step 7 has somewhere to write on acceptance. **The commit is the
lock**, not the fields — the loop explains why.

**Copy, never symlink.** A project's brief is its own; lessons learned
writing one propagate back into the schema, never retroactively into an
already-written brief. **A locked brief is never edited:** re-opening a design
is a new brief with `supersedes:` naming it.

## What this skill is not

**Not a governance framework.** It produces a design brief — no task IDs, no
sprints, no `.ai/` layout opinion, no status enum beyond the two lock
values. That layer is the one convention owned by `project-workflow`
(`00.CONVENTIONS.md` + `20/30/35`, `S###.T###`), with `project-migration` to
retrofit it (ADR-0066); this skill adds none. The brief's **shape** is
project-workflow's `design` schema (`ADR-0069`), and **decomposing** an
accepted brief into ADRs and task briefs is project-workflow's too
(`references/decompose.md` there).

The pull is real: a brief with a status field starts to resemble a task
brief, which invites an ID scheme, which invites a sprint. It stops at the
lock fields.

**Not implementation sequencing.** `loops/project-build/` consumes the
accepted brief and **does not edit it** (`ADR-0019` clause 1.4).

## Running it

With a human present, run the loop through `/run-design-brief`
(`loops/design-brief/`; in the plugin `/ai-toolbox-skills:run-design-brief`),
or follow `loops/design-brief/loop.md` directly. Never write or lock a brief
without steps 6-7: human acceptance, then the commit as lock. Without a human,
use the method only and say the brief is a proposal.

## Maintaining

Content changes bump `metadata.version` above (`ADR-0003`). If a method rule
and the loop ever disagree, the loop wins on sequence and exit conditions;
this skill wins on method.

# ADR-0070 — A brief records its estimated cost and agent usage at close

**Status**: accepted (the human, 2026-12-12); clause 1 amended by ADR-0078 (when the lines are written: at each session's end, from agent-watch's `cost` tool, summed per session)
**Date**: 2026-12-11
**Sprint / task**: `S019.T024`

## Context

On 2026-12-11 the human asked for model and cost per agent in the agent-watch mod (`S019.T023`) and for the delivery dashboard to show what each task cost. Nothing on disk records it: a session's tokens and models live in the client's transcript, which is gone or out of reach by the time a dashboard is built, and git records commits, not spend. The dashboard reads only the `.ai/` layer and git, offline, and CI builds the published copy (ADR-0029), so a figure it shows has to be written into a brief first. The decision touches every project's briefs, because the task schema is project-workflow's.

## Decision

1. **One optional line, written at close.** When the agent closes a task it copies agent-watch's session totals into the brief, after `**Summary**:` or under the Status block in the `- Status:` bullet layout:
   `**Cost**: $4.10 est. · 1.24M tok · opus-5-5 $2.90 · sonnet-5-5 $1.20 · list prices 2026-11-03`
   (the USD total marked `est.`; total tokens; one `model $amount` per model, largest first; the date of the price table). Tokens of a model the price table lacks are written `· 40k tok unpriced` before the date, and make the total a lower bound, shown with `+`; a model with a turn priced only in part ends its amount in `+`, and then the total does too (`$0.01+ est. · 150k tok · haiku-5-5 $0.01+ · …`), and a `+` on one without the other is refused; an empty session is `$0.00 est. · 0 tok · list prices <date>`, a record of zero spend. The legacy `- Cost:` bullet parses the same way.
2. **An estimate at list prices, not the bill.** Subscriptions, discounts, caching credits and failed calls make the real charge differ; every figure the dashboard shows is labelled "est.", and the price-table date travels with it.
3. **Unknown is not zero.** A brief without the line has no cost. The dashboard sums only recorded lines and states how many closed tasks have none, so a partial record never reads as a cheap sprint.
4. **A malformed line is reported, never guessed.** The reader takes all four parts or nothing, and names the brief in an advisory; it never gates: the dashboard is a view, not a gate.
5. **Agent usage beside it, the same way.** Added the same day at the human's request: an optional `**Agents**:` line (or `- Agents:`), one entry per agent type (task-orchestrator's roles such as `reviewer` or `investigator`, or a plain subagent type such as `Explore`), entries joined by `; `, fields by ` · `:
   `**Agents**: reviewer 2 runs · 1 ok 1 partial · 1.23M tok · $2.40 · sonnet-5-5 · 3m46s; investigator 1 run · 1 ok · 243k tok · $0.49 · sonnet-5-5 · 2m10s`
   The model field is one model for every run or a mix (`sonnet-5-5 ×2, opus-5-5 ×1`), with an optional ` (req <model>)`; an unpriced type writes `$—`, a partly priced one `$1.10+` (a lower bound); `**Agents**: none` records a session that ran none. agent-watch's printer is the reference for these forms. Outcomes and a mix must count the runs and a type appears once, or the line is refused whole, as in 4. The dashboard sums runs, outcomes, tokens, est. cost, model mix and time per type, over every task and per sprint.
6. **The schema owns the lines.** `schemas/task.md` names both; the rendered templates and `references/dashboard.md` follow from it. agent-watch prints the formats; `parse_cost` and `parse_agents` in `dashboard/pm_briefs.py` are their readers.

## Alternatives considered

- **Read the client's transcripts at build time.** Rejected: they are per-machine, per-client and absent in CI, where the dashboard is published; the figure would differ by who built it.
- **A side file (`.ai/costs.tsv`).** Rejected: a second owner of a fact about one task, and a merge hotspot for parallel MRs, the problem the generated plan sections just removed (S019.T020).
- **Record the bill.** Not available to an agent; the list-price estimate is what can be computed offline and reproduced.
- **Count a missing line as $0.** Rejected: it understates every sprint with unrecorded work and hides the gap.

## Consequences

- Every project on project-workflow 11 may carry the line; older briefs stay valid and count as unknown.
- The figure is only as good as agent-watch's totals at close: work done in another session, by a subagent agent-watch did not see, or by a human is not in it.
- The format is shared by two components kept in step by hand (agent-watch's printer and `pm_briefs.parse_cost` / `parse_agents`); a change to one must be made in the other.

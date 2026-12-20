# 0078 — A brief's cost lines are recorded at each session's end and summed

**Status**: proposed (accepted by merging `S019.T068`'s merge request)
**Date**: 2026-12-20
**Sprint / task**: `S019_PostS18`, `S019.T068`
**Amends**: ADR-0070 clause 1 (when the lines are written, and by what)

## Context

ADR-0070 defined a brief's `**Cost**:` and `**Agents**:` lines, and the delivery dashboard reads them; the portfolio dashboard is about to read them too. On 2026-12-20 no real closed brief carried them. Three reasons: `/agent-watch cost` is a slash command, which only a person can type, so an agent closing a task cannot get its own figures; no step of closing asked for them; and agent-watch's figures are one session's, from when it loaded, while ADR-0070 expects one line per brief. A task worked over two sessions, or a session that closes two tasks (`session-rules.md`, rule 2), had no rule.

## Decision

1. **A tool, not only a command.** agent-watch 0.17.0 registers `cost` (`mcp__agent-watch__cost`): its answer is `/agent-watch cost`'s two lines, unchanged, then `Session: <id>`. Its presence is how an agent knows agent-watch is loaded.
2. **A step of every session's end on a task.** Where the tool exists, the agent calls it at the end of each session that worked on a task, and at the task's close, before the last commit, and pipes the answer unchanged into `scripts/brief_cost.py record <brief>`. Where it does not exist, nothing is written: the cost stays unknown, never `$0` (ADR-0070 clause 3).
3. **One record per session, the lines their sum.** The brief keeps one `<!-- cost session <id>: <Cost> | <Agents> -->` record per session under the two lines, and the lines are rewritten as the sum of every record: totals, tokens and unpriced tokens add; models merge by name; a `+` on any session's model stays on the sum, and so on the total; per agent type, runs, outcomes, tokens, dollars, model runs and time add, `$—` beside a priced session becoming `$<usd>+`. Recording a session again replaces its record, so a session that records at a handover and again at the close counts once. A line pasted by hand with no record is kept as the record `earlier`.
4. **A session's spend lands once.** A session's figures cover everything it did, so where the same session already has a record on another brief in the same folder, that brief's share is taken off first. A difference that would fall below zero (an agent's run changed outcome between the two records) is not guessed at: the Cost record is refused, and the Agents line is left off that brief, with the reason printed.
5. **Price dates.** Each session's figure stays priced at the table it was computed with; nothing is repriced. The summed line names the newest table's date, and `record` prints the dates when they differ. A reader of the line cannot tell that the sessions used different tables; the records under it can.
6. **The check notes a missing line; it never fails.** The task schema names `close_fields: Cost, Agents`; `check-artifact.sh` on a completed brief without them passes and prints `note: no cost recorded`. The gate's many-artifact pass says nothing, since briefs closed before this decision, and sessions without agent-watch, are legitimate.
7. **The shape is unchanged.** The lines are ADR-0070's. The writers in `pm_briefs.py` (`format_cost`, `format_agents`) mirror agent-watch's printers, except that they always write cents (`$123.40`, where agent-watch writes `$123`). Every line they write is read back by `parse_cost` or `parse_agents` before it is written.

## Alternatives considered

- **Add each session's figures to the line already there, with no record.** Simplest, and what the request proposed. Rejected: a session that records twice would count twice, and a re-run could not be told from a new session.
- **One line per session.** Rejected: ADR-0070 and both readers expect one line, and the portfolio export would have to learn to add them.
- **Leave the command and ask the person to type it.** Rejected: it fails in every unattended run, which is where most closes happen.
- **Attribute spend to tasks inside agent-watch.** More exact for a session that works two tasks, but it needs agent-watch to know which task each turn served. Taking off the other brief's record gets the same total without it.

## Consequences

- Briefs closed with agent-watch loaded carry both lines from now on; older briefs stay unknown, and are not backfilled.
- The figure is still a lower bound in ways the line does not show: turns before agent-watch loaded, sessions this one started (ADR-0076 keeps `cost` to the session's own), and work done without agent-watch.
- agent-watch writes an amount under half a cent `<$0.01`, which `parse_cost` and `parse_agents` never read; `brief_cost.py` records it as `$0.00`, the cent rounding every amount gets, so the brief holds only the readers' forms. Its `$123` form (amounts from $99.995) and `$1.2k` (from $999.50) are rounded past the cent: `$1.2k` does not parse, and `$123` can break `parse_cost`'s rule that model amounts add up to the total within a cent per model. `brief_cost.py` refuses such a line and says why. Writing cents there is a change to agent-watch's printer, which is the owner's call (`S019.T068`'s report).

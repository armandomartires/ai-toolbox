# Agent MRs: author repair and the docs-only fast lane

Read this when agents (not a person) open the merge requests of a project that has a merge service or other automatic merge step, and plan or closing MRs keep waiting on rebases and approvals. It builds on `generated-sections.md`: in its view mode MRs that change different briefs share no line, so most rebases need no repair; with committed blocks they conflict in the blocks, and without either on the same lines whatever is done here.

Label names below (`<hold>`, `<high-risk>`, `<pause>`) are placeholders: the defaults are empty lists, and the project fills in its own labels.

Both rules are **opt-in, off by default**, and each needs a decision recorded by the human (an ADR or the task brief), because both change who can land a change.

## Author repair (the author rebases its own MR)

When the merge step refuses an agent's own MR because it is behind or conflicts, or its pipeline failed for an infrastructure reason, the agent that authored it repairs it instead of leaving it for a person.

1. Fetch. Rebase the MR's branch in a temporary worktree.
2. A conflict in a GENERATED block, or in a stated size or "Last updated" line (committed-block mode only; a view has none): `python3 scripts/ai_index.py repair`, `git add`, continue. Never merge the generated text by hand.
3. A conflict anywhere else (a brief, code): **stop and escalate**. Do not guess.
4. Run the project's gates, including `ai_index.py check`.
5. Push with `--force-with-lease`, to the author's own agent branch only (for example `agent/<tool>/*`). Never force-push a protected or shared branch, and never push to the default branch.
6. A pipeline refusal that the log shows to be transient (network, HTTP 5xx, runner lost): retry the failed job once instead of pushing. A real test failure is reported, not retried in a loop.
7. Comment on the MR once: what was rebased onto which commit, which blocks were regenerated, the gate result and the new head.

**Loop limits** (`author_repair` in `.ai-workflow.json`; the numbers are cautious defaults, the label is the project's):
- the agent ignores its own events: its push or comment never triggers another repair;
- at most **5** bot-to-bot exchanges per MR per hour (repair comments and merge-service notes together);
- the project's `pause_label` (for example `<pause>`) on the MR stops it; enabling author repair is refused until it is set;
- at most **3** rebases per MR and **1** job retry per pipeline, then it escalates to the human with the reason and the files, in one comment.

**Why this is a decision.** `AGENTS.md` and `templates/reference/git-workflow.md` forbid rewriting shared history without authorization. A force-push of a rebased agent branch is a bounded exception, so it needs a recorded authorization: `author_repair.enabled` is refused until `authorized_by` names the ADR or task. An approval given for a head usually does not carry over to a rebased one if the diff changed: for a held MR the human approves again, which the fast lane removes for docs-only changes.

## The docs-only fast lane

A change that touches only the project's planning documents carries no risk a human approval would reduce, yet a `<hold>` label or a required approval makes it wait. The lane lets such a change merge once its checks are green, with no `hold` and no approval.

**A change qualifies** (`scripts/check_docs_only.py verdict`) when all hold:
- the lane is enabled (`fast_lane.enabled`);
- every changed path matches `allow` (default `<root>/**`, the `.ai/` layer) and none matches `deny` (default `<root>/decisions/**`: a decision record is a decision) or `protected` (the project's own protected paths: `AGENTS.md`, CI files, rules, anything that changes how work is governed);
- no label in `blocking_labels` (default empty; the project lists its own, such as `<high-risk>` and `<hold>`);
- it is not a **plan MR**: with `plan_mrs: "excluded"` (the default) a change that adds a task brief which is not done qualifies for nothing, because a plan often signs off a later live change. Set `"included"` only if the owner accepts unattended plan MRs;
- the full list of changed paths is known and not empty.

**Everything else keeps the human gates**: `<high-risk>` (review, then the owner's approval), code, roles, playbooks, CI, rules, protected paths, and any change to the lane itself (the guard, the merge-service rule, `.ai-workflow.json`'s `fast_lane` section).

**Two places check the paths, and a label never widens the lane.**
1. CI: `check_docs_only.py guard` (`assets/ci/`) fails a change that carries the `claim_label` (default `docs-only`) yet touches a path outside the lane. It reports the paths; it needs no token.
2. The merge service repeats the same test itself, from the target branch's copy of the rule (a branch can weaken the guard it is tested by), and writes the reason on the MR when it merges without an approval. It must treat a diff it cannot list in full as not docs-only. Anyone with write access can add a label, so a label may only make the rule stricter.

**Roll it out in steps, each its own MR:** (1) the decision record; (2) the generator and the CI check (`generated-sections.md`); (3) author repair; (4) the guard, report-only; (5) the merge-service rule behind a switch that is off, logging "would auto-approve" for a week; (6) switch it on, and the author stops adding `<hold>` to docs-only MRs. Steps that change the guard, the service or protected paths need the owner's approval.

**Rollback.** Set `fast_lane.enabled` to `false` (and the service's switch off); `<hold>` and approvals apply again at once. Author repair: disable the sweep, or put the `pause_label` on an MR.

## Decisions the project must make (defaults here are the cautious ones)

| Question | Default | Why |
|---|---|---|
| Do plan MRs use the fast lane? | No (`plan_mrs: "excluded"`) | a plan often signs off a later live change |
| May old closed roadmap rows move to a separate archive file? | Yes (`rolloff: "archive"`); `"shorten"` keeps one file | the size budget needs somewhere to put them; a project whose rules forbid splitting a file uses `shorten` |
| Is a risk label required? | No: paths decide; a label can only block | a label anyone can add must not grant an unattended merge |
| Which labels block the lane, and which pauses a repair? | None until the project names them | label names are the project's own |
| May agents force-push their own rebased branches? | No, until `authorized_by` names a decision | `AGENTS.md` rules forbid rewriting history without authorization |
| Is "Needs your attention" generated? | Only where the block's markers exist, from `**Owner attention**:` | a project may keep it hand-written |

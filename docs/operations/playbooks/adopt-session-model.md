# Playbook: the prompt that adopts the session model in a project (S020.T012)

For the owner. Send everything below the line, unchanged, as the first
message of a new session in the project's main checkout. It does not change
per project. The runbook's *Adopting the session model* section says which
projects can adopt now and which need a move first; do its *Once per host*
steps before you send it.

Checked against `ai-toolbox-skills` 0.2.11 (`project-workflow` 13.8.0): first
on a scratch project (`S020.T012`), then revised after llm-lab-console's
adoption (`S019.T038`) and its second pass (`S019.T050`).
`scripts/check-adoption-prompt.py` fails once a release is newer than the one
named here, so a copy that names an older release is an old copy. Where the
commands diverge, the runbook wins.

---

# Prompt: adopt the session operating model in this project

For: the managing agent of any ongoing project
From: Armando (owner), drafted with Claude on 2026-12-13, revised 2026-12-14

You manage this repository. Bring it onto the session operating model that
ai-toolbox ships in `ai-toolbox-skills` 0.2.11 (`project-workflow` 13.8.0),
without disturbing work in flight.

Follow this repository's own rules throughout: AGENTS.md, the conventions
file, the gates and the landing flow. Where this prompt disagrees with the
repository, the repository wins: tell me about the conflict instead of
working around it.

## Where the commands are

`PW` below is the `scripts/` folder of the `project-workflow` skill your
harness has installed:

- Claude Code: `~/.claude/skills/project-workflow/scripts`, or the
  `ai-toolbox-skills` plugin's `skills/project-workflow/scripts`.
- Codex: `~/.agents/skills/project-workflow/scripts`.
- OpenCode: `~/.config/opencode/skills/project-workflow/scripts`.

Its `SKILL.md` must say `version: "13.6.0"` or later. Never use a copy vendored
in this repository. If no installed copy is 13.6.0 or later, stop: updating it
is my step.

## What the model is

The rules are in `.ai/reference/session-rules.md`. That file arrives with step
2.1; until then, read it in the installed skill as
`$PW/../templates/reference/session-rules.md`. In short:

- A session works on one task at a time, in that task's worktree, named after
  the task id.
- A session may close several tasks only when they belong to the same sprint,
  and it writes each task's handover before it starts the next.
- An unrelated topic is always a new session.
- A session starts at the repository root.
- A session edits only its own repository. Work for another repository
  becomes a task there.

Two scripts support them:

- `bash $PW/doctor.sh` checks the environment at the start of a session. Exit
  2 means stop, exit 1 means report the warnings and go on. A `note` line says
  what to do next and changes no exit.
- `bash $PW/handover.sh write --task S###.T### < report` records the
  handover, the task report, in `.ai/sessions/S###.T###.md`. You write it as
  your last step.

The session adapters run the start check for you: your session opened with a
note headed "Session start check". Until this adoption lands, its first line
says the session model is not adopted here. The end hook only flags a missing handover.
OpenCode has no end hook, and Pi has no adapter. Without that note, the
adoption cannot pass step 5: step 1 stops for it.

If this session started in a worktree the app made (`.claude/worktrees/<slug>`
on `claude/<slug>`), that is expected: never edit, commit in or land it. Work
in the task's worktree (step 2) by its path. Archiving the session does not
remove the app's worktree; `worktree.sh remove <slug>` does, afterwards.

The ai-toolbox runbook decides the adoption steps:
<https://github.com/armandomartires/ai-toolbox/blob/master/docs/operations/runbook.md#adopting-the-session-model>.
Where this prompt and the runbook disagree, follow the runbook and tell me.
Its *Once per host* steps are mine, not yours.

## Ground rules for this adoption

- **Forward only.** Tasks already in flight finish under the old habits. Do
  not rename existing worktrees, branches or briefs, and do not rewrite
  history.
- **One adoption task.** Do all of this as one task in this repository, with
  its own brief, in the normal flow.
- **Stay in this repository.** If something needs a change in ai-toolbox or
  anywhere else, report it to me. Do not make it.
- **No secrets.** Never open, print or quote a secret value. A missing token,
  role or Vault mount is my step: tell me exactly what to create.

## Steps

### 1. Take stock (read-only)

Report the following to me before you change anything:

- Which `.ai/` framework this repository uses. The current one has
  `.ai/00.CONVENTIONS.md` and briefs named `tasks/S###.T###_*.md`. The older
  one has `.ai/context/`, `.ai/planning/` and `TASK-####` briefs. Or it uses
  none.
- The version of any copy of `project-workflow` vendored here.
- Every worktree (`bash $PW/worktree.sh list`), every unmerged branch
  (`git branch -a --no-merged origin/HEAD`), and every brief in progress,
  each with its task and its state. Ask me which sessions are still open:
  no script can see them.
- Which harnesses are used here: Claude Code, Codex, OpenCode or Pi.
- Where the checkout lives now (`git rev-parse --show-toplevel`), compared
  with its home (`bash $PW/repo-home.sh path`).
- Whether the "Session start check" note opened this session.
- What `bash $PW/doctor.sh` prints, line by line. Its `copies:` line lists
  every copy of `project-workflow` at another version (installed, plugin, or
  vendored here, which CI may run); its `main checkout:` line names the main
  checkout's branch and how far it is behind the default branch.
- The main checkout's branch (`git -C "$(dirname "$(git rev-parse
  --path-format=absolute --git-common-dir)")" branch --show-current`) and
  whether it is the default branch.
- The branch names this repository's rules ask for, beside the model's
  `agent/S###.T###`.
- This repository's gate: what CI runs, and whether it is one script or a
  list of commands.
- How `20.PLAN.md` and `30.ROADMAP.md` are kept: view mode (no `GENERATED`
  marker), generated blocks, or hand-written tables.

Then ask me these together, in one message, leaving out any that do not apply:

- Which sessions in the list are still open.
- Branch names, if this repository's rule differs from `agent/S###.T###`:
  adopt `agent/S###.T###`, or keep a tool prefix as `agent/<tool>/S###.T###`
  (`session.branch_tool`, step 2.4). A slug that is not the task id is not
  supported: the scripts read the task from the branch's last segment.
- The gate, if it is not `tests/validate.sh`: a script, or a list of commands
  (step 2.4).
- Hand-written plan tables: they stay for now, you add the adoption task's
  row by hand, and you name a follow-up task here that converts them to view
  mode (`.ai/reference/generated-sections.md`).

Stop here and tell me in any of these cases:

- No "Session start check" note opened this session: this host lacks the
  adapter for your harness. Give me the owner step for it, then stop. For
  Claude Code: `bash <ai-toolbox checkout>/scripts/install.sh --client
  claude-code`, then a new session. For Codex: `bash <ai-toolbox
  checkout>/scripts/install.sh --client codex`, then trust the hooks with
  `/hooks`. For OpenCode: `--client opencode`. I re-send this prompt after.
- The repository is not on the current framework. The older framework, or
  none, needs a full `project-migration` run, not this prompt.
- The checkout is not at its home. `doctor.sh` stops every session away from
  home, so the move comes first: go to step 4 now.

### 2. Adopt

Take a brief for the adoption task, then its worktree:
`bash $PW/worktree.sh add S###.T###`. It fetches and starts the branch at
the remote's default branch, whatever the main checkout has checked out; a
failed fetch starts it at the last-fetched one and says so. Work there.

1. **Templates.** Run `bash $PW/update-templates.sh --into . --check` and show
   me what it lists. Then run it with `--write`. It never overwrites a local
   edit: it writes each conflict as `<file>.new`. Merge each one by hand,
   delete the `.new`, and run
   `bash $PW/update-templates.sh --into . --write --accept <path>`. Repeat
   `--check` until it exits 0. Do not copy template files by hand.
2. **Sessions folder.** Create `.ai/sessions/` with a `.gitkeep` if it is
   missing.
3. **`AGENTS.md`.** Add this section, unless it is already there, and do not
   copy the rules themselves:
   ```
   ## Sessions
   Follow `.ai/reference/session-rules.md`. End every task with project-workflow's
   `scripts/handover.sh write` and the task report, committed with the task's last
   commit; a session adapter only reads and checks it. With no adapter, also run
   `scripts/doctor.sh` at the start (exit 2: stop and say why).
   ```
4. **Site values.** Only where a default does not fit, set them in
   `.ai-workflow.json` under `"session"`:
   - `"gate": "<script>"`, or a list of commands, `"gate": ["<cmd>",
     "<cmd>"]`, run in order, if this project's gate is not
     `tests/validate.sh`. `bash $PW/worktree.sh add` reports "no gate" when
     it cannot find one.
   - `"branch_tool": "<tool>"`, only if I chose `agent/<tool>/S###.T###` in
     step 1.
   - `"home_exception": "<why>"`, only if I have agreed that this checkout
     stays away from its home.
5. **Vendored copy.** If step 1 found a copy of `project-workflow` vendored
   here, re-vendoring it is your step, in this task, not a follow-up and not
   mine, so CI runs the same version as the templates: `bash $PW/vendor-skill.sh --into . --dest <its path> --write`
   (add `--adopt` if it has no `VENDORED.md`). Run the project's gate after.
6. **Plan tables.** If they are hand-written, add the adoption task's row by
   hand and write the brief of the follow-up task that converts them.
7. **Check.** Run `bash $PW/doctor.sh`. Fix what it marks `FIX (agent)`. List
   each `FIX (owner)` line as an owner step, with the complete command or
   setting I need. Run `bash $PW/doctor.sh --full` before you push.

You install nothing for the harnesses: the adapters are per host, and mine.

### 3. Drain what is open

For each worktree, branch and session found in step 1, propose one of:

- land it;
- park it: its own session writes its handover with `handover.sh write`;
- abandon it.

Wait for my answer on anything you did not start yourself. Then remove each
worktree whose branch is merged, with `bash $PW/worktree.sh remove <name>`. It
refuses when work would be lost. An app-made worktree (`.claude/worktrees/<slug>`)
goes the same way, by its slug: archiving its session does not remove it.

### 4. Move the checkout (only if it is away from home)

Do not move it yourself. When no other session is open, give me the exact
commands, written for this repository's paths. Its home is
`bash $PW/repo-home.sh path`, and its worktrees belong beside it in
`<home>-worktrees/<name>`:

```
mkdir -p "$(dirname <home>)" <home>-worktrees
mv <current> <home>
mv <each worktree> <home>-worktrees/<name>
git -C <home> worktree repair <home>-worktrees/<name> ...
git -C <home> worktree list
```

I will run them, then start a new session at the home with this prompt.

### 5. Prove it

After the adoption has landed, the main checkout must be on the default
branch and up to date, or a fresh session there sees neither the new
templates nor the handover. `doctor.sh` warns `main checkout:` when it is
not. Switching it is my step unless this repository's rules let you: give me
the command it prints.

Then ask me to start a fresh session in this repository with no explanation
from me. Adoption is done when that session:

- can state the current objective and the next action, from the repository
  and the latest handover (`bash $PW/handover.sh read`) alone;
- finds that `doctor.sh` passed at its start with exit 0 (`note` lines
  only, the app-worktree note among them), or exit 1 whose every warning is
  an owner step already listed in your report. A `vendored:` or `templates:`
  warning is never one: the vendored copy and the templates are current
  before the proof.

## Finish

Close the adoption task with the standard task report, written to its
handover with `handover.sh write`. Where the default branch takes merge
requests only, set the brief to `completed` in the task's own merge request:
merging it completes the task, with no second merge request to close it. Do not report it done before you have read
the result of its pipeline or merge request checks: put that result in the
report, or the reason you could not read it. Add:

- the list of owner steps still open;
- anything in the session model that did not fit this repository, so I can
  feed it back to ai-toolbox.

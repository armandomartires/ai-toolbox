# The reader test

Step 5 of `loops/design-brief/` has two parts: (a) the manager checks the
brief against step 1's constraints, and (b) a **reader test**. Part (a) asks
whether the brief satisfies what was asked. Part (b) asks whether someone who
did not take part in the design can **act on the brief alone**. A brief can
pass (a) and still be unbuildable: its author knows what it means, so the
gaps are invisible to the author.

## Who plays the reader

A **fresh `critic` call**: never the call that critiqued the candidates at
step 3, and never one that has seen the conversation. `critic` is read-only
and cannot fix, so it can only report what is missing. No new role: the
stance is different, the role is the same (`agents/critic/agent.md`).

The reader plays the **planner of `loops/project-build/`** and, after it,
project-workflow's decompose step (`skills/project-workflow/references/decompose.md`):
a naive implementer who takes the brief at its word. It is **not an
adversary**. It does not hunt for flaws in the design; it tries to start work
and reports where it cannot.

## What it is given and asked

Give it **the brief file and nothing else**: not the step-1 conversation, not
the candidates, not the critique. Whatever it would need from those is a gap
in the brief, which is the finding.

Ask it for one list: **every question it would have to ask before it could
write a plan**. A question is a thing the brief does not say, says two ways,
or says in a form no check could decide. Typical sources:

- an acceptance criterion with no way to measure it, or two that conflict;
- a commitment (`C#`) whose boundary is unclear, so an ADR could not be one
  sentence;
- a term used and never defined;
- a constraint the chosen approach seems not to meet;
- a choice the brief leaves to "implementation" without naming it under
  Open questions.

It reports questions, never fixes and never proposes a redesign.

## What the manager does with each question

Every question becomes one of two things, and none is dropped:

1. **A brief edit.** The manager answers it in the brief, from what the human
   confirmed. If the answer is not something the human confirmed, it is not
   the manager's to invent: ask the human at step 6, or take the second
   route. After editing, **re-check step 5(a) for the edited parts only**.
2. **A named entry under Open questions.** The question is written there as
   something implementation decides, and decomposition will queue it in
   `35.AD_HOC_TASKS.md`.

Record each question and what was done with it, for step 6.

## Limits

- **One reader test per iteration** (one pass through steps 2-6). Do not loop
  the reader until it has no questions: an empty list is one reader's result,
  not a property of the brief.
- **It is a filter, never acceptance** (`ADR-0019` clause 1.3). A reader with
  no questions, or all of them answered, does not accept the brief: step 6
  does, and the human decides it on the brief itself.
- It checks whether the brief is **buildable**, not whether the design is
  **right**. Right is the critique's and the human's.

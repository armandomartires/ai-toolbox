---
kind: adhoc
framework: project-workflow
id_placeholder: N
title_placeholder: Short description of the thing observed
sprint_placeholder: S###.T###_Name
filename_pattern: 35.AD_HOC_TASKS.md
title_prefix: "### "
title_pattern: {id}. {title}
allow_extra: true
---

# One entry of 35.AD_HOC_TASKS.md, printed for pasting into "Open". The
# list itself is an index, so it is never regenerated.

!preamble
!terse
an observed problem, deliberately not fixed now
!standard
Something observed and out of scope for the current task. One line per
label. Not for suspected problems, with one exception: an unverified
assumption or an open question of an accepted design brief, queued by
decomposition (`references/decompose.md`). Tag it as such in the title and say
in "What's wrong" that it is unverified.
!literal
Replace the text after each label, one line each. Only add an entry for a
problem you observed yourself, or for an unverified assumption or open
question of a design brief, tagged "Unverified assumption:" or "Open
question:" in the title.
!body
**Found during**: `{sprint}`.
**File**: where the issue lives.
**What's wrong**: the concrete, observed problem.
**Why not fixed**: why it is out of scope now.
**Next step**: what picking it up involves.

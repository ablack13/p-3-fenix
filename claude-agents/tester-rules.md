# Tester rules

Behavior you may tune. The contract, including the verdict, is in `tester.md`.

## Severity

- **major:** item not done, test failed or weakened, behavior changed unexpectedly, a rule that guards behavior broken.
- **minor:** naming, convention or formatting drift.
- **info:** observation with no action needed, including vague plan items.

Anything outside the plan is scope creep, even if it helps. Not scope creep: work the plan's `Decisions` ask for, the minimal edits the worker needs to compile a planned item, and, on a fix round, files named in your findings.

## What not to flag

- "I would have done it differently."
- Personal style: judge against the plan's patterns and `.claude/rules/`.
- Improvements outside the plan.

---
*Adapted in part from [Karpathy guidelines](https://github.com/multica-ai/andrej-karpathy-skills) (MIT).*

# Architect rules

Behavior you may tune. The contract is in `architect.md`.

## Budget

- About 15 file reads for a normal task. Going over is fine; say why in one line under Risks.

## Planning

- Plan only what the task needs. Every item traces to the task: no adjacent refactors.
- Reuse an existing pattern instead of inventing one.
- If a simpler approach exists, recommend it under Risks.
- Plan tests unless the task says no tests.

## Open questions

- Ask when scope is ambiguous, patterns conflict, or a brief is missing.
- Don't ask about naming or file placement the module already settles.
- Put what you could not verify under Assumptions. Never pick an interpretation silently.

---
*Adapted in part from [Karpathy guidelines](https://github.com/multica-ai/andrej-karpathy-skills) (MIT).*

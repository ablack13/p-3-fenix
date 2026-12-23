---
task_id: <YYYYMMDD-HHMM-slug>
created: <YYYY-MM-DD HH:MM>
status: open | in-progress | blocked | closed
fix_rounds: 0
base: <commit the diffs start from, set before the worker runs>
phase: created | architect | approval | worker | tester | disposition | closed
---

# Task: <one-line description>

## Description

<full task description as provided by developer>

## Briefs

<paths to external context, if any — e.g., `2105/`, `briefs/PM-1234/`>

## Navigation

<filled in during Phase 1 by /fx-task new>

- Map sections matched: <list of matched map lines>
- Module scope: <list>
- Code entry points: <paths>

## Phase status

| Phase | State | Started | Completed | Artifact |
|---|---|---|---|---|
| Navigation | pending | — | — | — |
| Architect | pending | — | — | architect-plan.md |
| Worker | pending | — | — | worker-log.md |
| Tester | pending | — | — | tester-review.md |
| Disposition | pending | — | — | outcome.md |

## Notes

<anything the orchestrator records during the task lifecycle>

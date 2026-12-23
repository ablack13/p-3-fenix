---
task_id: <YYYYMMDD-HHMM-slug>
agent: orchestrator
created: <YYYY-MM-DD HH:MM>
status: closed
disposition: <accepted | cancelled>
---

# Outcome: <one-line task summary>

## Final disposition

<accepted clean | accepted with findings | cancelled>

## Summary

| Phase | Result | Artifact |
|---|---|---|
| Navigation | matched <N> map sections, scope <modules> | task.md |
| Architect | plan with <N> items, <K> open questions resolved | architect-plan.md |
| Worker | <N> created, <M> modified, <K> deleted | worker-log.md |
| Tester | verdict=<verdict>, <X> findings, or skipped | tester-review.md or none |

## Files changed (final)

<copied from worker-log.md "Files changed">

## Findings disposition

| Finding | Severity | Action taken |
|---|---|---|
| <from tester-review.md> | major / minor / info | fixed / accepted / deferred |

## Follow-up items

- <anything carried into a future task>
- <if repo structure changed: "run /fx-init to refresh the repo map">

## Closed at

<YYYY-MM-DD HH:MM>

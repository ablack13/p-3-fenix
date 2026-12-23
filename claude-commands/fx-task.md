---
description: 'Navigate a task, or run it through architect, worker and tester'
disable-model-invocation: true
---

# /fx-task — Task navigation and dev workflow

$ARGUMENTS

Modes, based on the first word:

- **`new <description> [briefs:<path>]`** — file-based dev-team workflow.
- **`resume <id>`** — continue an unfinished task.
- **`<description>` (anything else)** — explicit navigation with visible classification, then proceed via main agent.

---

## Mode 1 — `new <description>` (dev-team workflow, file-based)

### Contract checks (apply to every agent)

- Pass file paths, not pasted content. Don't re-read source code yourself.
- After each agent check, cheaply: the reply starts with a `STATUS:` line; its file exists; the file's `status` matches; template sections that apply are filled; every plan item id is covered (log and review). If not, ask the same agent once to fix its output, then show the developer the problem.
- **task.md stays accurate:** `status` is `in-progress` while an agent runs and `blocked` while waiting on a blocker. Set `phase` before every dispatch, re-runs included. Change both only with `bash .claude/hooks/fx-phase.sh tasks/<task_id> <phase> [<status>]`, never by editing the frontmatter; wherever this file says to set them, use it. If it fails, fix that before dispatching.
- **One worker at a time:** before every worker dispatch, if another task's `task.md` has `phase: worker`, stop and say so.
- **Code guard:** run `bash .claude/hooks/fx-snapshot.sh` before and after the architect and the tester. If the two outputs differ, that agent changed project code: stop and tell the developer.

The task description is everything after `new`. Optional `briefs:<path>` (folder or file) attaches external context. The path can also be mentioned naturally in the description ("per 2105/spec.md", "see briefs/PM-1234/").

### Short path (check first)

If the change clearly fits in 1–2 files and touches no public API, `expect`/`actual`, Gradle file, DI wiring or DB schema, suggest doing it in the main session and wait for the developer to confirm. If confirmed: no agents and no task folder; make the change, then compile and run the relevant tests.

### Phase 0 — Create task folder

1. Generate `task_id` = `<YYYYMMDD-HHMM>-<short-slug-from-description>`.
2. If `tasks/<task_id>/` already exists, stop and say so; never reuse or overwrite it. If another task's `task.md` has `phase: worker`, stop: two workers in one working tree corrupt each other's diffs. Suggest `resume` or a separate `git worktree`. Otherwise create the folder.
3. Read `docs-meta/templates/task.md`. Write `tasks/<task_id>/task.md` populated with:
   - Description as provided.
   - Briefs paths if any.
   - Created timestamp.
   - `status: open`, `phase: created`.
   - All phase rows in the status table set to `pending`.

### Phase 1 — Navigation

The repo map lives in `CLAUDE.md` (between the `FENIX:MAP` markers) and is normally already in context. If it is empty in context, or `/fx-init` ran in this session, read `CLAUDE.md` from disk.

1. If the map is empty (only headings, comments and blank lines between the markers), abort with "run /fx-init first".
2. Match the description against `When you need X, look here` and `Entry points`. Pick the relevant lines.
3. Identify module scope from the map's `Modules` list. If ambiguous, list candidates and ask the developer once before proceeding. Don't guess.
4. Identify code entry points — the paths the matched map lines point to.
5. Identify briefs (from `briefs:<path>` arg or inline mentions).
6. Update `tasks/<task_id>/task.md` with the Navigation section filled in.
7. Set task.md frontmatter `phase: architect`.

Print navigation summary referencing the task file:

```
Task created: tasks/<task_id>/task.md

Map sections matched: <list of matched "When you need X" / entry-point lines>
Module scope: <list>
Code entry points: <paths>
Briefs: <path or "none">
```

### Phase 2 — Architecture

Models come from agent frontmatter: never pass a per-call `model` or `effort`. The one exception is the worker's `model`, taken from the plan's `Worker:` line.

Spawn the **`architect`** subagent via Task with `subagent_type=architect`. Pass:

```
{ task_dir: "tasks/<task_id>/" }
```

On a re-run add the developer's guidance.

The architect writes `tasks/<task_id>/architect-plan.md` and replies with its STATUS line.

After the architect completes, set task.md `phase: approval` and read the plan.

- `blocked` → show why; offer re-architect or cancel.
- Open questions → ask them first. Write each answer into the plan under `Decisions`. If an answer changes the items, send the plan back to the architect with the answer; otherwise set the plan's `status: proposed` yourself.
- Then, at `proposed`, show the approval gate. Copy these verbatim from the plan, never counts:

```
Architect plan ready: tasks/<task_id>/architect-plan.md

Worker: <the plan's `Worker:` line; the developer may change it>
Files: <every action + path from Items>
Decisions: <verbatim>
Assumptions: <verbatim>
Risks: <verbatim>
Verification: <tasks verbatim; mark any this machine cannot run>

  1. Approve — dispatch worker (say "skip review" to skip the tester).
  2. Edit — make corrections to the plan file, then dispatch.
  3. Re-architect — give different guidance, regenerate the plan.
  4. Cancel — write outcome.md as cancelled, close task.
```

If a Verification task cannot run here, ask whether to accept that gap and record the answer under `Decisions`; otherwise the review ends `blocked`.

On approve: update plan frontmatter `status: approved`. Then record the baseline once, before the first worker run:

```bash
BASE=$(git stash create); [ -n "$BASE" ] || BASE=$(git rev-parse HEAD); echo "$BASE"
bash .claude/hooks/fx-snapshot.sh --untracked > tasks/<task_id>/base-untracked.txt
```

Write `base: <sha>` into task.md frontmatter and set `phase: worker`. All diffs use BASE plus untracked files that are new or changed since `base-untracked.txt`, excluding `tasks/`.

### Phase 3 — Implementation

Spawn **`worker`** via Task with `subagent_type=worker` and `model` set to the plan's `Worker:` value (also on re-runs and `resume`). Pass `task_dir` only, except as below.

Right before **every** worker dispatch run `bash .claude/hooks/fx-dispatch.sh tasks/<task_id>`. If it prints `recover`, the previous worker died without writing its log: also pass `recover: yes`.

The worker writes `tasks/<task_id>/worker-log.md` and replies with its STATUS line.

After worker completes:
- Read worker-log.md.
- If the status is not `complete`, surface the blockers and go to the Fix loop. Never start the tester.
- If the status is `complete`: when the developer skipped review, write `review: skipped` into task.md frontmatter, set `phase: disposition` and go there. Otherwise set `phase: tester` and start the tester right away.

### Phase 4 — Review

Spawn **`tester`** via Task with `subagent_type=tester`. Pass `task_dir` only.

The tester writes `tasks/<task_id>/tester-review.md` and replies with its STATUS line.

Update task.md `phase: disposition`.

### Phase 5 — Disposition (human-only)

Read the tester-review.md verdict. If the developer skipped review there is no review file: show the worker's status instead. Present the disposition prompt:

```
Tester verdict: <pass | minor-issues | major-issues | blocked>

Review at: tasks/<task_id>/tester-review.md

Disposition options:

  1. Close — accept findings as noted, no further action.
  2. Re-dispatch worker — open new worker phase with tester findings as input.
  3. Re-architect — the plan itself was wrong.
  4. Cancel — revert (developer must run git operations).

Recommendation: <option N> based on <reasoning>.
```

Recommendation logic:
- Verdict `pass` or `minor-issues` the developer can live with → recommend option 1.
- Verdict `major-issues` or `blocked` → recommend option 2, or 3 when the findings show the plan is wrong.

### Fix loop

On `major-issues`, or a `blocked` worker, offer re-dispatch.

- **Record the answer first:** write what the developer decided into the plan under `Decisions`. The worker and the tester both work from the plan, so an answer kept only in chat looks like scope creep to the tester.
- **Re-architect first** when the answer changes items, scope, public API, dependencies or schema, or when the plan itself was wrong: offer it. Pass the answer as guidance, then show the approval gate again. The recorded `base` stays.

To re-dispatch, set `phase: worker`, then spawn the worker again with `task_dir` plus `tester-review.md` if there is one: it keeps done items, appends to the log and may edit files named in findings. Then set `phase: tester`; the tester checks the fixes and the whole Verification again. Count rounds in task.md `fix_rounds`; after 2, stop and ask the developer how to continue. If a `sonnet` worker has been `blocked` or drawn `major-issues` twice (first run included), suggest `opus` for the next round; on yes, update the plan's `Worker:` line. Never close the task on your own.

### Phase 6 — Outcome (only when the developer closes or cancels)

After the developer chose close or cancel:

1. Read `docs-meta/templates/outcome.md`. Write `tasks/<task_id>/outcome.md` filled with:
   - Final disposition.
   - Summary table with results from each phase.
   - Files changed (canonical list from worker-log.md).
   - Findings disposition table ("review skipped" when there is no review).
   - Closed-at timestamp.
2. Update task.md frontmatter:
   - `status: closed`.
   - `phase: closed`.
3. Update task.md phase status table — fill all completed phases.
4. **Map-refresh check:** if the worker created or deleted a module, moved an entry point, or changed the structure the repo map describes — note it in outcome.md `Follow-up items` and include the hint in the final summary.

Print final summary:

```
Task closed: tasks/<task_id>/

Phase summary:
  Architect plan       ✓ (approved)
  Worker log           ✓ (<N> items done)
  Tester review        ✓ (<verdict>)
  Disposition          ✓ (<chosen option>)

<if structure changed:>
⚠ This task changed repo structure the map describes.
Run /fx-init to refresh the repo map in CLAUDE.md.

Next: task is closed. Run /clear to drop this task's context and start fresh.
```

---

## Resume — `resume <id>`

Read `tasks/<id>/task.md`. If it is closed or missing, say so and stop. Otherwise continue from `phase`, reusing the files already there and the recorded `base`:

| phase | Continue with |
|---|---|
| `created` | navigation |
| `architect` | architect |
| `approval` | approval gate |
| `worker` | worker (keeps done items). If the task or its log is `blocked`, ask the developer for the answer first and handle it as in the Fix loop |
| `tester` | tester |
| `disposition` | disposition prompt |

If an agent died or returned no valid STATUS, offer resume or cancel.

---

## Mode 2 — `<description>` (explicit navigation only)

Used when the developer wants to see how a request maps onto the repo before normal execution.

1. If the repo map in `CLAUDE.md` is empty (markers with no content), direct user to `/fx-init` and stop.
2. Match $ARGUMENTS against the map. Pick relevant lines.
3. Identify module scope. Ask if ambiguous.
4. Print:

```
Task: $ARGUMENTS

Map sections matched: <list>
Module scope: <list>
Code entry points to open: <paths>

Plus: docs/info.md (if not already read this session)
```

5. Print it and continue without waiting; the developer can interrupt.
6. Read the entry points, follow code on demand, form a plan, present, proceed after approval.

This mode does NOT invoke architect/worker/tester. Navigation preview + normal task execution.

---

## If $ARGUMENTS is empty or unrecognized

Print:

```
Usage:
  /fx-task <description>             Explicit navigation — see classification, then form a plan.
  /fx-task new <description>         Dev-team workflow — architect → worker → tester (file-based).
  /fx-task resume <id>               Continue an unfinished task.

Examples:
  /fx-task fix the practice screen UI bug
  /fx-task new add a "skip card" button to practice screen briefs:2105/

Pass briefs:<path> to attach external specs, mockups, or logs.
```

Stop.

---

## Constraints

- Mode 1 is file-based throughout. Every agent writes to `tasks/<task_id>/`. Chat output is summary pointers.
- Never auto-accept tester verdicts. Disposition is always developer-decided.
- If the repo map is empty, stop and direct to `/fx-init`.
- Mode 1 uses architect → worker → tester unless the developer confirms the short path.
- Nobody in this workflow edits `CLAUDE.md`, `.claude/rules/`, or `docs/` — map refreshes are `/fx-init`'s job, suggested at close when structure changed.

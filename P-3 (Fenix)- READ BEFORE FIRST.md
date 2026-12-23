# P-3 (Fenix) — READ BEFORE FIRST

P-3 (Fenix) — comprehensive reference for the repo map, rules layer, and file-based dev workflow installed in this repo.

This file is the front door. Read it once before doing anything else.

---

## What this is

P-3 (Fenix) is a kit that gives Claude Code:

1. **A repo map** — a compact navigation index inside `CLAUDE.md` (modules, entry points, cross-cutting facts, "when you need X, look here"). Code is the source of truth; the map only points into it. No per-module prose docs, by design.
2. **A rules layer** — `.claude/rules/`: always-on git conventions, plus per-module invariants that auto-load when matching files are read.
3. **A file-based dev workflow** — architect → worker → tester delegation, all artifacts written to disk in `tasks/<task_id>/`.
4. **A safe install and uninstall** — adds files next to yours and removes only what it owns.

Five slash commands, three subagents, file conventions for `.claude/rules/` and `tasks/`. That's the whole surface.

### What changed in 4.0.0

v3's wings/rooms/drawers documentation system — per-module `docs/` trees, `/fx-doc`, the auditor/discoverer/freshness/linker agents, the hint index, the task router — is **removed**, not optimized. Generated prose docs had no privileged status in Claude Code's context: they loaded only on the happy path, went stale as code moved, and were bypassed by ad-hoc requests and post-compaction sessions. The map now lives in the memoized `CLAUDE.md` layer and git rules in always-on `.claude/rules/`, so both survive compaction and apply even to requests that never read a source file. If your team needs human-facing prose docs, keep them in a wiki — out of the agent's context path.

---

## How the pieces fit

```
your-project/
├── CLAUDE.md                 ← read every session: bootstrap, REPO MAP, navigation rule
├── _claude_backup/           ← (installer backups — IGNORED)
├── .claude/
│   ├── commands/             ← /fx-* slash commands
│   ├── agents/               ← architect, worker, tester + per-agent rules files
│   └── rules/
│       ├── git-workflow.md       ← always-on (no paths: — on purpose)
│       └── <module>.md           ← paths:-scoped, created by /fx-init on your approval
├── docs/
│   ├── info.md               ← authoritative project context (yours)
│   └── DISCLAIMER.md         ← session bootstrap messages (yours)
├── tasks/                    ← file-based dev workflow artifacts
│   └── <task_id>/
│       ├── task.md           ← task metadata + navigation
│       ├── architect-plan.md ← architecture phase output (the contract)
│       ├── worker-log.md     ← implementation phase output
│       ├── tester-review.md  ← review phase output
│       └── outcome.md        ← final disposition
└── docs-meta/                ← runbook + templates (operational reference)
```

Claude reads `CLAUDE.md` automatically every session — the map rides along and is re-read after compaction. Always-on rules load at session start. Path-scoped rules load when matching files are read. Everything else loads on demand.

---

## Slash commands — full reference

### `/fx-init`

Generate or refresh the repo map + scaffold rules. Idempotent.

**What it does (in phases):**

1. **Pre-flight** — locates the `FENIX:MAP` markers in `CLAUDE.md`, checks rules files, `docs/info.md`, `tasks/`.
2. **Discover** — one Sonnet `Explore` subagent reads build files and entry points and returns map, stack, project facts and rule candidates. Claims need `path:line` evidence, checked before you see them.
3. **Plan** — the only approval: the map (on a re-run, what was added, changed, removed), rules files, `info.md`, git conventions read from history, and the optional Gradle permission.
4. **Write** — replaces map content between the markers (appends the section if markers are missing), creates approved rules files from `docs-meta/templates/rules-module.md`, never overwrites existing ones.
5. **Top-level files** — drafts `info.md` if missing, fills `CLAUDE.md` placeholders (`Stack`, `Local environment`), creates `tasks/`.

Re-run any time the structure changes — only the text between the markers is regenerated; everything else in `CLAUDE.md` is yours.

### `/fx-init upgrade [version]`

Update the installed kit from inside Claude Code. Resolves the target release, shows a plan, runs `install-online.sh` on approval. See "Upgrading" in `README.md` / `docs-meta/runbook.md`.

### `/fx-info`

Read-only status check. Cheap, fast, doesn't trigger anything.

Reports: map status (modules mapped, or EMPTY → run `/fx-init`), rules counts (always-on vs path-scoped), `CLAUDE.md` placeholder state, open/closed tasks, kit version, changed and missing kit files.

### `/fx-task <description>`

Explicit navigation — see the classification before work begins.

Prints which map sections matched, the module scope, and which code entry points will be opened. Then continues; interrupt to override. No subagents involved.

### `/fx-task new <description> [briefs:<path>]`

File-based dev-team workflow. A small change (1–2 files, no public API, `expect`/`actual`, Gradle, DI or DB schema change) can be done in the main session if you confirm. Otherwise six phases:

1. **Create task folder** at `tasks/<task_id>/` with `task.md`.
2. **Navigation** — match against the in-context repo map → `map_sections`, `code_entry_points`, `module_scope`. Aborts to `/fx-init` if the map is empty.
3. **Architecture** — `architect` writes `architect-plan.md`. Approval gate.
4. **Implementation** — `worker` builds, tests and writes `worker-log.md`. The tester starts automatically.
5. **Review** — `tester` writes `tester-review.md`. Verdict: pass / minor-issues / major-issues / blocked.
6. **Disposition + outcome** — human chooses: close / re-dispatch worker / cancel. Re-dispatch loops worker → tester (2 rounds, then it asks again). `outcome.md` is written when you close or cancel. If the task changed repo structure, the close prints a **map-refresh hint** (`run /fx-init`).

All artifacts persist in the task folder. Chat output is brief pointers to files.

Optional `briefs:<path>` attaches external specs/mockups/logs. Can also reference paths inline.

### `/fx-task resume <id>`

Continues an unfinished task from the phase recorded in its `task.md`.

### `/fx-agent rules`

List all agent rules files for editing.

### `/fx-agent list`

List all agents with tool access.

### `/fx-uninstall`

`/fx-uninstall` shows the full list first. It removes kit files whose hash matches and the Fenix block in `CLAUDE.md`. It asks before touching files you changed, `docs/`, `tasks/`, generated rules or the map, and never deletes your files or backups. It copies `CLAUDE.md` to `_claude_backup/` before changing it.

Flag: `--dry-run`.

---

## Subagents — full reference

Each agent is a small specialized worker. Spawned by the main agent via the Task tool. Runs in fresh context with constrained tools.

Every agent has a sibling `<name>-rules.md` file for editable behavior. Run `/fx-agent rules` to see them all.

The architect and tester carry a `PreToolUse` hook (`.claude/hooks/fx-write-guard.sh`) that lets Edit/Write touch only their own task file. It runs only in a folder whose trust dialog you accepted (so never in a `claude -p` run), and Bash can bypass it, so `/fx-task` also compares the code before and after each of them.

Worker and tester run Gradle through `.claude/hooks/fx-gradle.sh`, which accepts compile and test tasks, `link*Framework*`, `detekt` and `detekt<SourceSet>`, `lint*`, `ktlintCheck`, `verify*Migration`, `help` and `projects`. It refuses publish, install, deploy and device tasks and anything that rewrites sources or baselines (`lintFix`, `updateLintBaseline`, `*Format`), and runs a task name only if it is exact. If your build turns on auto-correct for detekt or ktlint, those checks can still rewrite sources. `/fx-init` offers to allow it without a prompt, in `.claude/settings.local.json`, only on your yes. It is not a sandbox: Gradle still runs whatever your build files and tests contain.

#### `architect`
- **Model:** opus, medium effort. **Writes:** `<task_dir>/architect-plan.md` only.
- Turns the task, map lines and briefs into items with targets, patterns, success criteria and Verification tasks. Ends with `STATUS: proposed | needs-input | blocked`.

#### `worker`
- **Model:** sonnet, medium effort; the plan's `Worker:` line can pick opus for risky work (concurrency, interop, migrations, subtle domain logic). **The only Fenix agent that writes project code.** Never edits `CLAUDE.md`, `.claude/`, or `docs/`.
- Implements the plan, runs every Verification task, then writes `worker-log.md`. Ends with `STATUS: complete | blocked`.

#### `tester`
- **Model:** sonnet, medium effort. **Writes:** `<task_dir>/tester-review.md` only.
- Reviews the real diff and runs Verification itself before reading the worker's log. Ends with `STATUS: pass | minor-issues | major-issues | blocked`.

---

## File conventions

### Rules (`.claude/rules/`)

```
.claude/rules/
├── git-workflow.md          ← always-on: commit/PR/branch conventions (edit the placeholders!)
└── <module>.md              ← per-module invariants, loads on a matching file
```

Per-module rules carry `paths:` frontmatter:

```yaml
---
paths:
  - "modules/feature/practice/**"
---
```

Keep scoped files under ~40 lines — invariants, not documentation. `/fx-init` suggests candidates and creates only what you approve; it never overwrites an existing rules file. **Do not add `paths:` to `git-workflow.md`** — unscoped is what makes git rules apply to "prepare a PR description".

### Tasks (file-based dev workflow)

```
tasks/<YYYYMMDD-HHMM-slug>/
├── task.md            ← description, briefs, navigation, phase status
├── architect-plan.md  ← architect output (the contract)
├── worker-log.md      ← worker output (status, commands, exit codes)
├── tester-review.md   ← tester output
└── outcome.md         ← final disposition
```

Status fields use these states:
- Plan items: `done` / `blocked` / `skipped`.
- Tester verdict: `pass` / `minor-issues` / `major-issues` / `blocked`.
- Task: `open` / `in-progress` / `blocked` / `closed`.

### Briefs (developer-supplied task context)

No fixed convention. Drop a folder anywhere in the repo (e.g., `2105/`, `briefs/PM-1234/`). Mention the path when you invoke `/fx-task new`.

---

## Task navigation — how it works

The repo map in `CLAUDE.md` is already in context every session. When you make a substantive request:

1. Claude matches it against `When you need X, look here` and `Entry points`.
2. Identifies module scope from the `Modules` list.
3. Reads `docs/info.md` (once per session), any briefs you mentioned, then the matched entry points.
4. Follows code on demand — imports, call sites — as far as the task requires. Reading files auto-loads their path-scoped rules.
5. Forms a plan, proceeds.

Silent for normal tasks. Use `/fx-task <description>` to see the navigation decision.

---

## The repo map — how it works

- `/fx-init` discovers modules from the project manifest (`settings.gradle.kts` or equivalent — never a directory scan) and dispatches ONE scan subagent to draft the five sections.
- You review the full map text before it's written. It replaces only the span between `<!-- FENIX:MAP:START -->` and `<!-- FENIX:MAP:END -->`.
- Budget ~120 map lines; `CLAUDE.md` under ~200 total. A growing map is absorbing documentation — push detail back into code or a scoped rules file.
- The map is a **hint, not truth**: agents confirm its claims against the code it points to. On mismatch, code wins and the architect notes it under Risks; re-run `/fx-init`.
- Refresh after structure changes: re-run `/fx-init`. `/fx-task new` reminds you at close when a task moved things around.

---

## Rules — how they load

- **Always-on** (`git-workflow.md`): load at session start, like `CLAUDE.md`. No `paths:` frontmatter — that's the feature.
- **Path-scoped** (`<module>.md`): load when Claude reads, writes or edits a file matching the glob. A change made with a shell command (`sed -i`) doesn't load them. They're summarized away at compaction and load again on the next match.
- Requires Claude Code ≥ 2.0.64. Before relying on the mechanics, run the two live checks in `docs-meta/runbook.md` § "Verify rules mechanics on your CLI version" (triggers, compaction survival). Keep rules at project level — user-level `~/.claude/rules/` with `paths:` were ignored (claude-code#21858).

---

## Install, upgrade, uninstall

**Install**

- Adds Fenix files next to yours. Your settings, hooks, skills, commands and agents stay active.
- Keeps your `CLAUDE.md` and adds one `FENIX:BEGIN … FENIX:END` block plus the map section; imports `AGENTS.md` if you have one.
- If a file of yours has the same path as a Fenix file (or an agent the same name), it stops before writing anything. Re-run with `--skip <path>`, `--replace <path>`, `--skip-all` or `--replace-all`.
- Upgrading from 3.2.0 or 4.0.0 also stops to ask about `CLAUDE.md`: `--old-claude keep|skip` (add your pre-Fenix text back, or leave it in `_claude_backup/`) and `--old-sections keep|drop` (old Fenix sections you edited).
- Writes `docs-meta/fenix-files.txt`: the version and a hash per kit file. Nothing edits it.

**Upgrade**

- Kit files are compared by hash. A file you changed is backed up to `_claude_backup/<version>-upgrade/` before it is replaced or removed; backups are never overwritten.
- Your `*-rules.md` edits stay, with the new version beside them as `*.new`.
- In `CLAUDE.md` only the Fenix block changes. `docs/`, `.claude/rules/` and `tasks/` stay.
- An interrupted run can simply be run again. Missing kit files are restored.
- A migration needs the `_claude_backup/` folder the old install made. If this checkout doesn't have it (a teammate's clone, a new worktree), the installer stops; `--without-backup` goes on without those files.
- A file you kept with `--skip` counts as changed: if a later kit changes it, it is backed up and replaced.
- 3.2.0 and 4.0.0 are migrated once: what the old install moved into `_claude_backup/` comes back, and `.fenix-manifest.json` is archived. 3.0.0 and 3.1.0 must upgrade to 3.2.0 first.

**Uninstall**

`/fx-uninstall` shows the full list first. It removes kit files whose hash matches and the Fenix block in `CLAUDE.md`. It asks before touching files you changed, `docs/`, `tasks/`, generated rules or the map, and never deletes your files or backups.

---

## Day-to-day workflows

### Quick fix — small task, scoped context

Just describe it normally:

> fix the bug in the wallpaper rendering when device rotates

Claude matches the map silently → opens the relevant entry points → reads only what the task needs. Forms a plan.

### Substantive new feature — full discipline

Use the dev-team workflow:

```
/fx-task new add a "skip card" button to practice screen briefs:2105/
```

Architect designs (with verification of versions, paths, API claims) → you approve → worker implements and verifies → tester reviews → you decide disposition.

All artifacts in `tasks/<task_id>/`. Re-runnable, auditable, paper trail.

### After the repo structure changes

```
/fx-init
```

Regenerates the map between the markers. Your `CLAUDE.md` sections outside the markers are untouched. `/fx-task new` reminds you at close when a task changed structure.

### Encoding a module invariant

Add it to that module's `.claude/rules/<module>.md` (or ask `/fx-init` to scaffold one). It'll auto-load whenever the module's files are read.

### Tuning agent behavior

```
/fx-agent rules
```

Lists all agent rules files. Open the one you want to tune in your editor. Save. Next invocation picks up the changes.

### Removing Fenix from the project

```
/fx-uninstall
```

Shows what will be removed and keeps your files unless you say otherwise.

---

## Common questions

**What if I add or rename a module?** Re-run `/fx-init` — the map regenerates between the markers; existing rules files are untouched.

**Where do I document a module now?** You don't — the code documents itself. Durable invariants go in the module's rules file; navigation goes in the map; team-facing prose goes in your wiki.

**Claude's plan contradicts the map.** Code wins. The architect notes the mismatch in Risks; re-run `/fx-init` to refresh the map.

**Claude ignores our git conventions on "prepare a PR description".** Check that `.claude/rules/git-workflow.md` exists and has NO `paths:` frontmatter — scoping it is what turns it off for promptless requests. Verify with `/context`.

**The architect picked the wrong version of a library.** Check "Assumptions" in `tasks/<task_id>/architect-plan.md`: anything listed there was not verified. Architect rules can be tuned in `.claude/agents/architect-rules.md`.

**Worker got blocked mid-execution.** Check `tasks/<task_id>/worker-log.md` "Blockers". Either resolve and re-dispatch, or cancel.

**I upgraded from 3.2.0 — where are my old docs?** In `_claude_backup/<version>-upgrade/`, exactly as they were (wings, rooms, drawers, reference scaffolding). Move anything still valuable into rules files or the map; hand-written `reference/` files were left in place.

**My CLI is older than 2.0.64.** `.claude/rules/` won't load. Upgrade Claude Code, or temporarily inline the git rules into `CLAUDE.md`.

---

## File reference table

| Path | Purpose | Edit by hand? |
|---|---|---|
| `CLAUDE.md` | Your notes, Fenix block, repo map | Yes — outside the FENIX markers |
| `_claude_backup/` | Installer backups | Delete when no longer needed |
| `docs-meta/fenix-files.txt` | Kit version + file hashes | No |
| `.claude/hooks/fx-*` | Installer, Gradle wrapper, module list, guards | No (changes are replaced on upgrade) |
| `.claude/rules/git-workflow.md` | Git/PR conventions (always-on) | Yes — fill the placeholders |
| `.claude/rules/<module>.md` | Per-module invariants (paths:-scoped) | Yes — the main edit point for module knowledge |
| `docs/info.md` | Authoritative project context | Yes |
| `docs/DISCLAIMER.md` | Session bootstrap messages | Yes |
| `tasks/<id>/*` | Per-task artifacts | Yes (in active tasks) |
| `.claude/commands/*.md` | Slash command definitions | Yes (to customize) |
| `.claude/agents/*.md` | Agent definitions | Yes (to customize) |
| `.claude/agents/*-rules.md` | Per-agent behavioral rules | Yes (the main edit point for agent behavior) |
| `docs-meta/runbook.md` | Full operational reference | Rarely |
| `docs-meta/templates/*` | File shape references | No |

---

## What to do next

If this is your first time:

1. Run `unzip p3-fenix-<version>.zip && ./p3-fenix-<version>/scripts/setup.sh` if you haven't (or the one-command installer).
2. Run `/fx-init` — generates the repo map, drafts `info.md`, suggests per-module rules.
3. Edit `.claude/rules/git-workflow.md` — check your commit/PR/branch conventions (`/fx-init` fills the placeholders or deletes them).
4. Run `/fx-info` — confirm the map is populated and rules are in place.
5. Run the two live checks in `docs-meta/runbook.md` § "Verify rules mechanics on your CLI version".
6. Try a real task: `/fx-task new <small task>` to feel the file-based workflow.

After a few cycles, the kit fades into the background. The map stays small, rules load themselves, tasks leave a paper trail. Uninstall is surgical when you need it.

---

*Last updated for: 5.0.0*

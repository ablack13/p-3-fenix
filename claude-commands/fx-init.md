---
description: 'Generate or refresh the repo map and rules; "upgrade" updates the kit'
disable-model-invocation: true
---

# /fx-init — Generate the repo map + scaffold rules

Bootstrap or refresh the P-3 context system: the repo map inside `CLAUDE.md`, the `.claude/rules/` files, and `docs/info.md`. Idempotent — safe to re-run; a re-run refreshes the map and fills gaps. Text between the map markers is regenerated, so manual notes belong outside them; nothing else you wrote is overwritten.

## Modes

- `/fx-init` — bootstrap or refresh (default). Phases 0–4 below.
- `/fx-init upgrade [version]` — update the installed Fenix kit. Reads the version from `docs-meta/fenix-files.txt`, queries GitHub for the latest release (or uses the pinned version), and runs `install-online.sh`. See "Upgrade mode" at the end of this file.

If the first argument is `upgrade`, jump straight to "Upgrade mode" and skip the bootstrap phases below.

## Phase 0 — Pre-flight (read-only)

1. Verify `CLAUDE.md` exists at repo root. If missing, abort and tell the user to run `scripts/setup.sh` (from the unzipped `p3-fenix-<version>/` distribution) first.

2. Check `CLAUDE.md`:
   - Locate the `<!-- FENIX:MAP:START` / `<!-- FENIX:MAP:END -->` markers.
     - Both present → map will be regenerated between them (refresh).
     - Missing (hand-edited or pre-4.0.0 file) → flag: the whole `## Repo map` section (with markers) will be appended; nothing else in the file is touched.
   - Has placeholder sections (`<!-- Filled in by /fx-init`, empty `## Stack` / `## Local environment`) → flag for population in Phase 4.

3. Check `.claude/rules/`:
   - `git-workflow.md` missing → flag (recreate from `docs-meta/templates/rules-git-workflow.md`).
   - Note which per-module rules files already exist — existing ones are NEVER touched.

4. Check `docs/info.md`:
   - Missing → flag for first-time draft in Phase 4.
   - Present and customized → leave alone.
   - Still the template (its first blockquote contains `<one-line description>`) → flag for first-time draft.

5. Check `tasks/` folder: missing → flag for creation in Phase 4.

## Phase 1 — Discover

1. Print current state from Phase 0 detection.

2. Read `docs/info.md` if customized. Code wins on facts (versions, modules, paths); `info.md` wins on conventions. List any fact in it that the code contradicts.

3. Discover modules. Gradle: `bash .claude/hooks/fx-modules.sh` prints `module <path> <dir>` (respecting `projectDir`) and `composite <dir>` for `includeBuild`. If it exits 3, includes are computed: run `bash .claude/hooks/fx-gradle.sh projects` and use that list. Other build tools: read their project manifest. Don't directory-scan.

4. **Spawn ONE scan subagent** (`subagent_type=Explore`, `model: sonnet`). Pass the module list, the current map (if any), `docs/info.md` and this instruction:

   > Scan this repo once. You may read build files and entry-point source files, never whole modules. Return, total under 160 lines:
   > 1. **Map:** `### Modules` (name, path, one-phrase purpose), `### Entry points (where to start reading)`, `### Cross-cutting facts`, `### When you need X, look here` (6–12 lines), `### Build and test` (per module type, the common compile and test task, only if the build files define it).
   > 2. **Stack and local environment:** toolchain versions, how to build and run.
   > 3. **info.md facts:** module purposes, conventions, CI, external services.
   > 4. **Rule candidates:** per module, invariants an agent could break (DI scope, threading, feature gates, forbidden patterns). Zero is a valid answer.
   > Every invariant and every cross-cutting fact (DI, threading, DB, network) needs `path:line` evidence. No evidence, leave it out. Never guess. Keep lines of the current map that are still true.

   The scan runs in the subagent. Don't read build files yourself: it would pull every module's detail into this context.

5. **Verify before showing anything.** Every module from step 3 is in the map; composite builds are listed separately; report any that is missing. Every path exists. For every citation, print just that line (`sed -n '<line>p' <path>`) and confirm it supports the claim. Drop what fails and list it in the plan.

## Phase 2 — Plan (the only approval)

Output the whole plan, then stop and wait. Nothing is written before this approval, and nothing asks for a second one.

- The map: full text on a first run; on a re-run, what is **added**, **changed** and **removed**.
- The `path:line` evidence behind each cross-cutting fact and invariant, and what was dropped. Evidence stays out of the map.
- Suggested per-module rules files. Existing rules files listed as "kept as-is".
- `docs/info.md` draft, if flagged. `CLAUDE.md` `Stack` and `Local environment` text, if flagged.
- `git-workflow.md` lines marked "edit me": the value inferred from `git log` and branch names. Lines history can't answer go into one question; unanswered lines are deleted.
- If `_claude_backup/` exists: offer a `permissions.deny` entry `Read(./_claude_backup/**)` for `.claude/settings.local.json`, added only on an explicit yes.
- The Gradle permission offer (Gradle projects): show these rules for `.claude/settings.local.json`, say that the wrapper runs compile, test and check tasks only, and that Gradle runs whatever the build files and tests contain. They are added only on an explicit yes, keeping existing settings.
  ```
  Bash(bash .claude/hooks/fx-gradle.sh *)
  Bash(bash .claude/hooks/fx-snapshot.sh *)
  Bash(bash .claude/hooks/fx-dispatch.sh *)
  Bash(bash .claude/hooks/fx-phase.sh *)
  Bash(bash .claude/hooks/fx-baseline.sh *)
  ```
- Whether markers exist (refresh in place) or the section will be appended; whether `tasks/` will be created.

## Phase 3 — Write the map + rules

On approval, write everything approved, including the `git-workflow.md` lines and the permission rules:

1. **Map:** replace everything between `FENIX:MAP:START` and `FENIX:MAP:END` in `CLAUDE.md` with the approved content. If markers are missing, append the full `## Repo map — ALWAYS navigate from here` section (markers included) at the end of `CLAUDE.md`. Never edit between `FENIX:BEGIN` and `FENIX:END`. Never touch content outside the markers.
2. **Always-on rules:** if `git-workflow.md` is missing from `.claude/rules/`, copy it from `docs-meta/templates/rules-git-workflow.md`. Never overwrite existing ones.
3. **Per-module rules:** for each APPROVED suggestion, instantiate `docs-meta/templates/rules-module.md` as `.claude/rules/<module-name>.md` with real `paths:` globs and the verified invariants, each naming its `path` and symbol. A module with no invariants gets no rules file.  Skip modules the developer rejected.

## Phase 4 — Generate top-level files

### `docs/info.md`

If flagged in Phase 0:
1. Draft it from the scan's facts, matching the template structure, with the project name in the title line.
2. Save the version approved in Phase 2.

### `CLAUDE.md` placeholders

If flagged:
1. Populate `## Stack` from discovered toolchain.
2. Populate `## Local environment` with sensible defaults.
3. Save the version approved in Phase 2.

DO NOT replace the bootstrap protocol, task navigation rule, slash commands list, or subagents list.

### `tasks/` folder

If flagged:
1. Create `tasks/`.
2. Create `tasks/.gitkeep` (empty file, ensures the folder is committable).

## Non-destructive guarantees

- Map regeneration touches ONLY the text between `FENIX:MAP:START` and `FENIX:MAP:END`.
- Content outside the markers is user-owned — never rewritten (placeholder fills excepted).
- Existing `.claude/rules/*.md` files are never overwritten or deleted.
- `info.md` customized → never touch.
- `tasks/` content untouched on re-run.
- `docs-meta/fenix-files.txt` is never edited.

## Rules policy

DO NOT auto-generate a rules file per module. Suggest candidates in Phase 2; create only what the developer approves. A rules file with nothing real to say is context noise.

## Final output

```
/fx-init complete

Repo map: refreshed in place / appended (markers were missing) — <N> modules, <M> map lines
Always-on rules: git-workflow.md — present / created
Per-module rules created: <list or "none">   (existing files kept as-is: <list>)

CLAUDE.md placeholders populated: yes/no
info.md: drafted / left untouched
tasks/: created / already present

Next: run /clear so the new map is loaded. Put manual notes outside the map
markers: a re-run regenerates what is between them. Re-run /fx-init after big
structure changes.
```

---

## Upgrade mode — `/fx-init upgrade [version]`

Reached only when the first argument is `upgrade`. Updates the installed Fenix kit by invoking `install-online.sh` from inside this Claude Code session. No need to leave the chat.

### Phase A — Pre-flight

1. Read the installed version: line 1 of `docs-meta/fenix-files.txt`, or `fenix_version` in `.fenix-manifest.json` for a 3.x/4.x install. If neither exists, abort:
   ```
   ⚠ Fenix is not installed in this repo.
   Run the installer first:
     curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh | bash
   ```

2. If a target version was passed (`/fx-init upgrade <x.y.z>`), use it. Otherwise resolve the latest release tag:
   ```bash
   curl -fsSL https://api.github.com/repos/ablack13/p-3-fenix/releases/latest \
     | python3 -c "import json,sys; print(json.load(sys.stdin).get('tag_name','').lstrip('v'))"
   ```
   If the call fails, abort with the error and suggest passing a version.

3. Same version → "Already on <version>." Stop. Installed is newer → refuse. Stop.

4. Run `git status --porcelain` and show uncommitted files. Suggest committing first.

### Phase B — Plan

```
Fenix upgrade: <installed> → <target>

- Kit files are replaced; ones you changed are backed up first.
- Your *-rules.md edits stay; new versions are saved beside them as *.new.
- CLAUDE.md: only the FENIX block changes. docs/, rules and tasks/ stay.
- Backups: _claude_backup/<target>-upgrade/

Approve to proceed? (yes / no)
```

Wait for explicit approval.

### Phase C — Execute

```bash
set -o pipefail; curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh | FENIX_VERSION=<target> bash
```

If it lists clashing files (exit 3, nothing changed), ask per file and re-run with `bash -s -- --skip <path>` or `--replace <path>`. If it says `CLAUDE.md needs your decision` (same exit 3), show those lines, ask the developer each question and re-run with their `--old-claude` / `--old-sections` flags; never choose for them. If it says a backup folder is not in this checkout, show that message and stop: the developer decides where to run it. On any other failure show the last 20 lines; running it again is safe.

### Phase D — Report

Show the installer's "Check these" list verbatim, then: run `/clear`, and `/fx-init` to refresh the map.

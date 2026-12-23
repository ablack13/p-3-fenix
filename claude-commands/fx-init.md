---
description: 'Generate or refresh the repo map and rules; "upgrade" updates the kit'
disable-model-invocation: true
---

# /fx-init — Generate the repo map + scaffold rules

Bootstrap or refresh the P-3 v4 context system: the repo map inside `CLAUDE.md`, the `.claude/rules/` files, and `docs/info.md`. Idempotent — safe to re-run; a re-run refreshes the map and fills gaps. Text between the map markers is regenerated, so manual notes belong outside them; nothing else you wrote is overwritten.

## Modes

- `/fx-init` — bootstrap or refresh (default). Phases 0–4 below.
- `/fx-init upgrade [version]` — update the installed Fenix kit. Reads `.fenix-manifest.json`, queries GitHub for the latest release (or uses the pinned version), and runs `install-online.sh` to apply the upgrade JSON. See "Upgrade mode" at the end of this file.

If the first argument is `upgrade`, jump straight to "Upgrade mode" and skip the bootstrap phases below.

## Phase 0 — Pre-flight (read-only)

1. Verify `CLAUDE.md` exists at repo root. If missing, abort and tell the user to run `scripts/setup.sh` (from the unzipped `p3-fenix-<version>/` distribution) first.

2. Check `CLAUDE.md`:
   - Locate the `<!-- FENIX:MAP:START` / `<!-- FENIX:MAP:END -->` markers.
     - Both present → map will be regenerated between them (refresh).
     - Missing (hand-edited or pre-4.0.0 file) → flag: the whole `## Repo map` section (with markers) will be appended; nothing else in the file is touched.
   - Has placeholder sections (`<!-- Filled in by /fx-init`, empty `## Stack` / `## Local environment`) → flag for population in Phase 4.

3. Check `.claude/rules/`:
   - `git-workflow.md` / `fenix-conventions.md` missing → flag (they ship with setup.sh; recreate from `docs-meta/templates/` copies if absent).
   - Note which per-module rules files already exist — existing ones are NEVER touched.

4. Check `docs/info.md`:
   - Missing → flag for first-time draft in Phase 4.
   - Present and customized → leave alone.
   - Still the template (its first blockquote contains `<one-line description>`) → flag for first-time draft.

5. Check `tasks/` folder: missing → flag for creation in Phase 4.

6. Check `.fenix-manifest.json`:
   - Missing → first-time install or pre-manifest install. Will be created in Phase 4 listing all files Fenix manages.
   - Present → read it. Phase 4 will only append entries, not regenerate from scratch.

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
- The Gradle permission offer (Gradle projects): show these rules for `.claude/settings.local.json`, say that Gradle runs whatever the build files and tests contain. They are added only on an explicit yes, keeping existing settings.
  ```
  Bash(bash .claude/hooks/fx-gradle.sh *)
  Bash(bash .claude/hooks/fx-snapshot.sh *)
  ```
- Whether markers exist (refresh in place) or the section will be appended; whether `tasks/` will be created.

## Phase 3 — Write the map + rules

On approval, write everything approved, including the `git-workflow.md` lines and the permission rules:

1. **Map:** replace everything between `FENIX:MAP:START` and `FENIX:MAP:END` in `CLAUDE.md` with the approved content. If markers are missing, append the full `## Repo map — ALWAYS navigate from here` section (markers included) at the end of `CLAUDE.md`. Never touch content outside the markers.
   Manifest entry: `{action: "modify", path: "CLAUDE.md", phase: "init", changes: "repo map refresh"}`.
2. **Always-on rules:** if `git-workflow.md` or `fenix-conventions.md` is missing from `.claude/rules/`, copy it from `docs-meta/templates/rules-*.md`. Manifest entry per created file. Never overwrite existing ones.
3. **Per-module rules:** for each APPROVED suggestion, instantiate `docs-meta/templates/rules-module.md` as `.claude/rules/<module-name>.md` with real `paths:` globs and the verified invariants, each naming its `path` and symbol. A module with no invariants gets no rules file. Manifest entry per file. Skip modules the developer rejected.

## Phase 4 — Generate top-level files

### `docs/info.md`

If flagged in Phase 0:
1. Draft it from the scan's facts, matching the template structure, with the project name in the title line.
2. Save the version approved in Phase 2.
3. Add to manifest: `{action: "create", path: "docs/info.md", phase: "init"}`.

### `CLAUDE.md` placeholders

If flagged:
1. Populate `## Stack` from discovered toolchain.
2. Populate `## Local environment` with sensible defaults.
3. Save the version approved in Phase 2.
4. Manifest entry: `{action: "modify", path: "CLAUDE.md", phase: "init", changes: "populated placeholders"}`.

DO NOT replace the bootstrap protocol, task navigation rule, slash commands list, or subagents list.

### `tasks/` folder

If flagged:
1. Create `tasks/`.
2. Create `tasks/.gitkeep` (empty file, ensures the folder is committable).
3. Manifest entry.

### `.fenix-manifest.json`

If missing, create it. Otherwise, append entries from this run.

Format:
```json
{
  "fenix_version": "4.0.0",
  "installed_at": "<timestamp>",
  "actions": [
    {"action": "create", "path": "CLAUDE.md", "phase": "install"},
    {"action": "backup-move", "path": "CLAUDE.md", "to": "_claude_backup/CLAUDE.md", "phase": "install"},
    {"action": "create", "path": ".claude/rules/git-workflow.md", "phase": "install"},
    {"action": "modify", "path": "CLAUDE.md", "phase": "init", "changes": "repo map refresh", "timestamp": "..."},
    {"action": "create", "path": ".claude/rules/shared-core.md", "phase": "init", "timestamp": "..."},
    ...
  ]
}
```

## Non-destructive guarantees

- Map regeneration touches ONLY the text between `FENIX:MAP:START` and `FENIX:MAP:END`.
- Content outside the markers is user-owned — never rewritten (placeholder fills excepted).
- Existing `.claude/rules/*.md` files are never overwritten or deleted.
- `info.md` customized → never touch.
- `tasks/` content untouched on re-run.
- Manifest never deletes entries; only appends.

## Rules policy

DO NOT auto-generate a rules file per module. Suggest candidates in Phase 2; create only what the developer approves. A rules file with nothing real to say is context noise.

## Final output

```
/fx-init complete

Repo map: refreshed in place / appended (markers were missing) — <N> modules, <M> map lines
Always-on rules: git-workflow.md, fenix-conventions.md — present / created
Per-module rules created: <list or "none">   (existing files kept as-is: <list>)

CLAUDE.md placeholders populated: yes/no
info.md: drafted / left untouched
tasks/: created / already present
Manifest: .fenix-manifest.json (<entry-count> entries total)

Next: run /clear so the new map is loaded. Put manual notes outside the map
markers: a re-run regenerates what is between them. Re-run /fx-init after big
structure changes.
```

---

## Upgrade mode — `/fx-init upgrade [version]`

Reached only when the first argument is `upgrade`. Updates the installed Fenix kit by invoking `install-online.sh` from inside this Claude Code session. No need to leave the chat.

### Phase A — Pre-flight

1. Read `.fenix-manifest.json`. If missing, abort:
   ```
   ⚠ Fenix is not installed in this repo (no .fenix-manifest.json).
   Run the installer first:
     curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh | bash
   ```

2. Extract `installed_version` from the manifest's `fenix_version` field.

3. If a target version was passed (`/fx-init upgrade 4.0.0`), use it as `target_version`. Otherwise resolve the latest release tag:
   ```bash
   curl -fsSL https://api.github.com/repos/ablack13/p-3-fenix/releases/latest \
     | python3 -c "import json,sys; print(json.load(sys.stdin).get('tag_name','').lstrip('v'))"
   ```
   If the call fails (network, rate limit), abort with the curl error and suggest passing an explicit version.

4. Compare versions:
   - `installed == target` → print "Already on <version>. Nothing to do." Stop.
   - `installed > target` → warn "Installed version (<X>) is newer than target (<Y>). Refusing." Stop.
   - `installed < target` → proceed to Phase B.

5. Check for uncommitted changes in Fenix-managed paths:
   ```bash
   git status --porcelain -- .claude/ docs-meta/ CLAUDE.md "P-3 (Fenix)- READ BEFORE FIRST.md" 2>/dev/null
   ```
   If output is non-empty, surface it and ask the developer to either commit, stash, or explicitly confirm before continuing — `upgrade-replace` will back up the current copies but overwriting uncommitted work is irreversible without `git stash`.

### Phase B — Plan

Print the upgrade plan:

```
Fenix upgrade plan

Current: <installed_version>
Target:  <target_version>

Strategy:
  - Replace kit-owned files (agent definitions, slash commands, runbook, workflow templates).
  - Preserve user content (CLAUDE.md outside managed markers, docs/info.md,
    your edits to .claude/rules/ — see the upgrade JSON for exceptions).
  - Create new files added in <target_version> (if any).
  - Pre-change copies → _claude_backup/<target_version>-upgrade/

Uncommitted changes in Fenix-managed paths:
  <list, or "none">

Approve to proceed? (yes / no)
```

Wait for explicit approval. Don't dispatch automatically.

### Phase C — Execute

On approval, run the installer. If no version was pinned:

```bash
curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh | bash
```

If a version was pinned:

```bash
FENIX_VERSION=<target_version> bash -c "$(curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh)"
```

Capture stdout/stderr. The installer detects the existing manifest, dispatches `scripts/upgrades/<from>-to-<to>.json` from inside the temp-extracted kit, and writes results back into the repo.

On non-zero exit:
- Surface the installer's last 20 lines of output.
- Common causes: no upgrade JSON for the transition; downgrade attempt; network failure mid-download. The temp dir is auto-cleaned via trap, so the repo is not left with stray artifacts.

### Phase D — Report

On success, print:

```
Fenix upgraded: <installed_version> → <target_version>

Backups: _claude_backup/<target_version>-upgrade/
  - Contains pre-upgrade copies of every file marked `replace` or `remove`.
  - Diff against your current files if you customized any agent rules.

Recommended follow-ups:
  1. Review docs-meta/runbook.md and any *-rules.md files you had customized.
     Diff against _claude_backup/<target_version>-upgrade/ to see what was overwritten.
  2. If the upgrade replaced CLAUDE.md (the 4.0.0 upgrade does), copy your custom
     sections back from _claude_backup/<target_version>-upgrade/CLAUDE.md, then run
     /fx-init to generate the repo map. If it was preserved, sync wanted changes from
     the new template.
  3. Check the version line in docs/DISCLAIMER.md — it is user-owned, upgrades never
     touch it, so its banner may still name the old version.
  4. Run /clear to drop the old context. The next session will load the upgraded
     commands and agents.
```

### Notes

- The upgrade overwrites `.claude/commands/fx-init.md` itself during execution. The in-flight invocation is unaffected (its instructions are already in context), but subsequent `/fx-init upgrade` calls will use the new version's behavior.
- If the kit ships no `scripts/upgrades/<installed>-to-<target>.json`, the installer fails fast rather than silently merging. Multi-step upgrades (e.g. 3.1.0 → 4.0.0) require upgrading through an intermediate kit first, unless a direct upgrade JSON is shipped.
- `/fx-uninstall` removes Fenix entirely after an upgrade — it does not revert to the previous version. Manually copy from `_claude_backup/<version>-upgrade/` if you need pre-upgrade content.

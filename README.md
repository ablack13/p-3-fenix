# P-3 (Fenix) — Repo Map + Rules + Dev Team Kit

Drop-in starter kit for any multi-module project. A repo map in `CLAUDE.md`, behavior rules in `.claude/rules/`, and a file-based dev-team workflow. Code is the source of truth — no per-module prose docs.

## Contents

```
p3-fenix-<version>/
├── README.md                    ← this file
├── runbook.md                   ← main runbook (full operational details)
├── LICENSE
├── P-3 (Fenix)- READ BEFORE FIRST.md  ← full reference for commands/agents/workflows
├── scripts/
│   ├── setup.sh                 ← installer and upgrader (idempotent)
│   ├── install-online.sh        ← one-command online installer
│   └── legacy/                  ← 3.2.0 and 4.0.0 file hashes, for migration
├── claude-hooks/
│   ├── fx-kit.py                ← install, upgrade, migration, status, uninstall
│   └── fx-*.sh                  ← Gradle wrapper, module list, guards, task phase, baseline and dispatch
├── claude-commands/
│   ├── fx-init.md               ← /fx-init (repo map + rules scaffolding; upgrade mode)
│   ├── fx-info.md               ← /fx-info
│   ├── fx-task.md               ← /fx-task <description> | new | resume
│   ├── fx-agent.md              ← /fx-agent rules | list
│   └── fx-uninstall.md          ← /fx-uninstall (removes Fenix, keeps your files)
├── claude-agents/
│   ├── architect.md             ← designs implementation plans (read-only on code)
│   ├── architect-rules.md       ← architect behavioral rules
│   ├── worker.md                ← executes plans (only writer of project code)
│   ├── worker-rules.md          ← worker behavioral rules
│   ├── tester.md                ← reviews worker output (read-only on code)
│   └── tester-rules.md          ← tester behavioral rules
└── templates/
    ├── CLAUDE.md                ← repo-root file: bootstrap, inline repo map, navigation rule
    ├── DISCLAIMER.md            ← docs/DISCLAIMER.md (editable bootstrap ritual)
    ├── info.md                  ← docs/info.md template
    ├── rules-git-workflow.md    ← .claude/rules/git-workflow.md (always-on)
    ├── rules-module.md          ← per-module rules template (paths:-scoped)
    └── task.md, architect-plan.md, worker-log.md, tester-review.md, outcome.md
                                  ← dev-workflow artifact templates
```

## What's new in v5.0.0

### Breaking changes

- **No more `.fenix-manifest.json`.** `docs-meta/fenix-files.txt` (version + hash per kit file) replaces it, and per-version upgrade JSON is gone.
- **Install no longer moves your `.claude/` or `CLAUDE.md` aside.** Fenix adds its files next to yours and one marked block to your `CLAUDE.md`. Name clashes stop the install.
- **Upgrading from 3.2.0 or 4.0.0 asks two questions about `CLAUDE.md`** and changes nothing until you answer: whether to add your pre-Fenix text back, and whether to keep old Fenix sections you edited.
- **`fenix-conventions.md` is gone;** its content is in the Fenix block.
- **New agent contracts and file formats.** Every agent replies with a `STATUS:` line; `architect-plan.md`, `worker-log.md` and `tester-review.md` have new layouts. Finish or close open tasks before upgrading.
- **Agents pin their models:** architect on Opus, worker and tester on Sonnet (the plan can pick Opus for risky work).
- `/fx-init`, `/fx-task` and `/fx-uninstall` run only when you type them.

### Improvements

- `/fx-task`: worker must build before handover, tester reviews the real diff and re-runs the checks, approval gate shows the plan text, bounded fix loop, `/fx-task resume <id>`, short path for small changes, guards against architect or tester editing code.
- `/fx-init`: invariants and cross-cutting facts need `path:line` evidence, one approval, multi-line and composite Gradle modules, build and test tasks in the map.
- Fixed: an interrupted upgrade could overwrite the backup of your `CLAUDE.md`.
- Gradle: Worker and tester run Gradle through `.claude/hooks/fx-gradle.sh`, which accepts compile and test tasks, `link*Framework*`, `detekt` and `detekt<SourceSet>`, `lint*`, `ktlintCheck`, `verify*Migration`, `help` and `projects`. It refuses publish, install, deploy and device tasks and anything that rewrites sources or baselines (`lintFix`, `updateLintBaseline`, `*Format`), and runs a task name only if it is exact. If your build turns on auto-correct for detekt or ktlint, those checks can still rewrite sources. `/fx-init` offers to allow it without a prompt, in `.claude/settings.local.json`, only on your yes. It is not a sandbox: Gradle still runs whatever your build files and tests contain.
- `/fx-uninstall` keeps your text and copies `CLAUDE.md` to `_claude_backup/` before changing it.

Measured on a three-file Kotlin project, one run per cell, agents only (no orchestrator); 4.0.0 agents on Opus 5.6:

| Task | 4.0.0 | 5.0.0 |
|---|---|---|
| Small | 111 s, $0.82, 241k tokens | 85 s, $0.41, 242k tokens |
| Medium | 207 s, $1.26, 436k tokens | 141 s, $0.60, 368k tokens |

Token counts include cached input. All four runs passed review with green tests. Measured before the final pre-release fixes.

### Upgrading from 4.0.0 or 3.2.0

Commit first, then run `/fx-init upgrade` or the installer. The migration brings back what the old install moved into `_claude_backup/`, keeps your map and edits, and lists anything you should check. See [Upgrading](#upgrading-an-existing-install).

## What's new in v4.0.0

**v4 removes the documentation system.** Wings/rooms/drawers, `/fx-doc`, the module-auditor, module-discoverer, freshness-scanner, reference-linker, the hint index, the task router, and the doc cache are gone — not optimized, removed. The v3 product was a docs layer; the v4 product is **navigation + rules + workflow**.

Why: generated prose docs had no privileged status in Claude Code's context — they loaded only when the happy path explicitly read them, went stale the moment code moved, and were bypassed entirely by ad-hoc requests and post-compaction sessions. Meanwhile the two layers that *do* have privileged status were underused. v4 moves everything there:

- **Repo map in `CLAUDE.md`** — a ~120-line navigation index (modules, entry points, cross-cutting facts, "when you need X, look here") between `FENIX:MAP` markers, generated and refreshed by `/fx-init`. `CLAUDE.md` is re-read after compaction, so the map survives where read-once docs didn't.
- **`.claude/rules/`** — in 4.0.0, `git-workflow.md` and `fenix-conventions.md` shipped **always-on** (no `paths:` frontmatter on purpose), so git conventions apply even to requests that never read a source file ("prepare a PR description"). Per-module rules are `paths:`-scoped and auto-load when matching files are read. Requires Claude Code ≥ 2.0.64.
- **The architect → worker → tester workflow stays** — now driven by matched map sections and code entry points instead of rooms and wings. Agents read code on demand; the map is a hint, the code is the truth.
- **Manifest-driven upgrade sweep** — upgrading a 3.2.0 install moves every generated doc (wings, rooms, drawers, reference scaffolding) into `_claude_backup/4.0.0-upgrade/`. Auditor-filled prose is human-approved content: archived, never hard-deleted.

Human-facing prose documentation, if your team needs it, belongs in a wiki — not in the agent's context path.

## What's new in v3.2.0

- **Delta-gated audits** — `/fx-doc audit` / `update` spawned a `module-auditor` only for modules whose documented sources actually changed, or that still held unfilled stubs, decided from a cheap per-doc `git log` gate over `docs-meta/.fenix-cache.json`.
- **Reliable manifest writes** — `setup.sh`'s manifest append passes values through the environment and fails loudly instead of swallowing errors.

*(3.2.0 docs-system features are removed in 4.0.0 — kept here as release history.)*

## What's new in v3.1.0

- **Karpathy-aligned agent rules** — architect surfaces assumptions and resists scope creep, worker resists overcomplication, tester demands verifiable success criteria. Adapted from the [Karpathy guidelines skill](https://github.com/multica-ai/andrej-karpathy-skills) (MIT). *(Still present in 4.0.0.)*
- **`/clear` nudge on task close** — `/fx-task new` ends with a prompt to clear context. *(Still present.)*
- AI-optimized doc output and the 70-line doc cap. *(Removed with the docs system in 4.0.0.)*

## What's new in v3.0.0

- **All commands prefixed with `fenix-`** — no collision with built-ins, consistent namespace.
- **Dev-team agents** — `architect`, `worker`, `tester` for the architect → worker → tester workflow via `/fx-task new`. *(The surviving core of the kit.)*
- **Per-agent rules files** — every agent has a `<name>-rules.md` sibling for editable behavior. Run `/fx-agent rules` to see them.

## Install

> **Run from the root directory of your project** — the same directory where you launch Claude Code (`claude`). The installer writes into `$(pwd)`.

### One-command install (recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh | bash
```

This downloads the latest release zip into a temp dir, extracts it, runs the installer against your repo root, and cleans up after itself.

Pin a specific version:

```bash
FENIX_VERSION=5.0.0 bash -c "$(curl -fsSL https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh)"
```

Want to inspect the installer before running? Read it at <https://github.com/ablack13/p-3-fenix/blob/main/scripts/install-online.sh>.

### Manual install (download → unzip → run)

```bash
curl -LO https://github.com/ablack13/p-3-fenix/releases/download/5.0.0/p3-fenix-5.0.0.zip
unzip p3-fenix-5.0.0.zip
./p3-fenix-5.0.0/scripts/setup.sh
rm -rf p3-fenix-5.0.0 p3-fenix-5.0.0.zip
```

### After install

Open Claude Code in this project and run:

```
/fx-init
```

It scans the repo via a single subagent, generates the repo map inside `CLAUDE.md` (between the `FENIX:MAP` markers), drafts `docs/info.md`, and suggests per-module rules files — you approve what gets created.

### What the installer does

- Adds Fenix files next to yours. Your settings, hooks, skills, commands and agents stay active.
- Keeps your `CLAUDE.md` and adds one `FENIX:BEGIN … FENIX:END` block plus the map section; imports `AGENTS.md` if you have one.
- If a file of yours has the same path as a Fenix file (or an agent the same name), it stops before writing anything. Re-run with `--skip <path>`, `--replace <path>`, `--skip-all` or `--replace-all`.
- Upgrading from 3.2.0 or 4.0.0 also stops to ask about `CLAUDE.md`: `--old-claude keep|skip` (add your pre-Fenix text back, or leave it in `_claude_backup/`) and `--old-sections keep|drop` (old Fenix sections you edited).
- Writes `docs-meta/fenix-files.txt`: the version and a hash per kit file. Nothing edits it.

### Upgrading an existing install

Two ways:

**From inside Claude Code (recommended):**

```
/fx-init upgrade
```

Shows a plan and runs the installer on approval. Pin a target with `/fx-init upgrade <x.y.z>`.

**From the shell** — run the installer again.

- Kit files are compared by hash. A file you changed is backed up to `_claude_backup/<version>-upgrade/` before it is replaced or removed; backups are never overwritten.
- Your `*-rules.md` edits stay, with the new version beside them as `*.new`.
- In `CLAUDE.md` only the Fenix block changes. `docs/`, `.claude/rules/` and `tasks/` stay.
- An interrupted run can simply be run again. Missing kit files are restored.
- A migration needs the `_claude_backup/` folder the old install made. If this checkout doesn't have it (a teammate's clone, a new worktree), the installer stops; `--without-backup` goes on without those files.
- A file you kept with `--skip` counts as changed: if a later kit changes it, it is backed up and replaced.
- 3.2.0 and 4.0.0 are migrated once: what the old install moved into `_claude_backup/` comes back, and `.fenix-manifest.json` is archived. 3.0.0 and 3.1.0 must upgrade to 3.2.0 first.

### Uninstall

`/fx-uninstall` shows the full list first. It removes kit files whose hash matches and the Fenix block in `CLAUDE.md`. It asks before touching files you changed, `docs/`, `tasks/`, generated rules or the map, and never deletes your files or backups. It copies `CLAUDE.md` to `_claude_backup/` before changing it.

### Prerequisites

- `unzip`, `python3` (install and uninstall), bash 3.2+ (stock macOS works) or zsh.
- Claude Code ≥ 2.0.64 (`.claude/rules/` support). Check with `claude --version`.

### Recommended `.gitignore` additions in your project

If you keep the zip / unzipped folder in your project root briefly during install, make sure they don't get committed:

```
# P-3 (Fenix) distribution artifacts (clean up after install)
p3-fenix-*.zip
p3-fenix-*/

# Fenix backups (the installer adds this line when it first backs something up)
_claude_backup/

# Per-user Claude Code settings
.claude/settings.local.json
```

## Defaults baked in

| Question | Default |
|---|---|
| Module discovery | From the project manifest (`settings.gradle.kts` or equivalent) — never directory-scan |
| Repo map location | Inline in `CLAUDE.md` between `FENIX:MAP:START/END` markers |
| Map size budget | ~120 lines of map; keep the whole `CLAUDE.md` under ~200 |
| Map refresh | Re-run `/fx-init` after structure changes; `/fx-task new` hints at close when needed |
| Always-on rules | `git-workflow.md` — no `paths:` frontmatter, on purpose; kit conventions live in the `CLAUDE.md` block |
| Per-module rules | Suggested by `/fx-init`, created only on approval; never overwritten once created |
| Per-module prose docs | None, by design — code is the source of truth |
| Worker write authority | Worker only — architect and tester are read-only on project code |
| Tester escalation | Human-only — no auto-retry |

To change a default, edit `runbook.md` or the relevant agent rules file.

---

## License

MIT — see [LICENSE](LICENSE).

Copyright © 2026 Dumb Quokka. You may use, copy, modify, and redistribute this kit, provided the copyright notice and license text are preserved. Original repository: <https://github.com/ablack13/p-3-fenix>.

## Acknowledgments

Per-agent behavioral rules (architect, worker, tester) include guidance adapted from the [Karpathy guidelines skill](https://github.com/multica-ai/andrej-karpathy-skills) by multica-ai (MIT licensed). Inline attribution is preserved in each `claude-agents/*-rules.md` file. The original skill derives from [Andrej Karpathy's observations on LLM coding pitfalls](https://x.com/karpathy/status/2015883857489522876).

---

*Last updated for: 5.0.0*

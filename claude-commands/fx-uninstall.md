---
description: 'Remove Fenix files from this repo'
disable-model-invocation: true
---

# /fx-uninstall — Remove Fenix, keep your content

The script decides what is Fenix's from `docs-meta/fenix-files.txt`. Don't delete files yourself.

## Steps

1. Preview: `python3 -I .claude/hooks/fx-kit.py uninstall`. It changes nothing. If it says `fenix-files.txt` is missing, show its explanation and stop.
2. Show the full output. Then ask, separately for each, about every item under the two "Keep" lists: changed kit files, `docs/info.md`, `docs/DISCLAIMER.md`, `tasks/`, generated rules, the repo map. The default is keep. If work is uncommitted, suggest `git stash push -u` first.
3. Also show, and ask before removing, lines Fenix may have added: in `.claude/settings.local.json` or `.claude/settings.json` the `permissions` entries that mention `.claude/hooks/fx-` or `_claude_backup`. Never touch other settings.
4. On confirmation: `python3 -I .claude/hooks/fx-kit.py uninstall --apply`, adding `--remove <name>` for each item the developer chose to delete.
5. Report what was removed and what stayed. The previous `CLAUDE.md` is in `_claude_backup/`. `_claude_backup/` and its `.gitignore` line stay.

`--dry-run` in $ARGUMENTS stops after step 2.

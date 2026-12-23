#!/usr/bin/env bash
# Sets phase and status in a task's frontmatter, nowhere else:
#   fx-phase.sh tasks/<id> <phase> [<status>]
set -euo pipefail

file="${1:-}/task.md" phase="${2:-}" status="${3:-}"
die() { echo "fx-phase: $*" >&2; exit 1; }
[[ -f "$file" ]] || die "no such file: $file"
case "$phase" in created|architect|approval|worker|tester|disposition|closed) ;; *) die "unknown phase: $phase" ;; esac
case "$status" in ''|open|in-progress|blocked|closed) ;; *) die "unknown status: $status" ;; esac

tmp="$file.tmp"
awk -v phase="$phase" -v status="$status" '
  /^---\r?$/ { n++ }
  n == 1 && /^phase:/ { $0 = "phase: " phase; p = 1 }
  n == 1 && /^status:/ { if (status != "") $0 = "status: " status; s = 1 }
  { print }
  END { exit !(p && s) }
' "$file" > "$tmp" || { rm -f "$tmp"; die "$file has no phase and status in its frontmatter"; }
mv "$tmp" "$file"
echo "phase: $phase${status:+, status: $status}"

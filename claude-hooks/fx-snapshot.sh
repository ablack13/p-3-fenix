#!/usr/bin/env bash
# Prints every path that differs from HEAD (tracked or untracked) with a content
# hash. Run before and after an agent: any difference means it changed code.
#   fx-snapshot.sh              full snapshot
#   fx-snapshot.sh --untracked  untracked files only
set -euo pipefail

SKIP=(':(exclude)tasks' ':(exclude,glob)**/.kotlin/**' ':(exclude,glob)**/.gradle/**')

git rev-parse --verify -q HEAD >/dev/null || { echo "fx-snapshot: no commit yet" >&2; exit 1; }

list() {
  [[ "${1:-}" == "--untracked" ]] || git diff --name-only --no-renames --relative -z HEAD -- . "${SKIP[@]}"
  git ls-files --others --exclude-standard -z -- . "${SKIP[@]}"
}

[[ "${1:-}" == "--untracked" ]] || git rev-parse HEAD

list "${1:-}" | while IFS= read -r -d '' path; do
  if [[ -e "$path" ]]; then
    hash="$(git hash-object -- "$path" 2>/dev/null || echo unreadable)"
  else
    hash="deleted"
  fi
  printf '%s %s\n' "$hash" "$path"
done

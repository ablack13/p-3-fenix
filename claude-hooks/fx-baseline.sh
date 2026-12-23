#!/usr/bin/env bash
# Records what the task's diffs start from, once: fx-baseline.sh tasks/<id>
# Writes `base:` into task.md and base-untracked.txt, then prints the commit.
set -euo pipefail

dir="${1:-}" file="${1:-}/task.md"
die() { echo "fx-baseline: $*" >&2; exit 1; }
[[ -f "$file" ]] || die "no such file: $file"
grep -q '^base:' "$file" || die "$file has no base: line"

old="$(awk '/^---\r?$/ { n++ } n == 1 && /^base:/ { print $2; exit }' "$file" | tr -d '\r')"
if [[ "$old" =~ ^[0-9a-f]{40,64}$ ]]; then echo "$old"; exit 0; fi

base="$(git stash create)"
[[ -n "$base" ]] || base="$(git rev-parse --verify -q HEAD)" || die "no commit yet"
bash "$(dirname "$0")/fx-snapshot.sh" --untracked > "$dir/base-untracked.txt"
awk -v base="$base" '/^---\r?$/ { n++ } n == 1 && /^base:/ { $0 = "base: " base } { print }' "$file" > "$file.tmp"
mv "$file.tmp" "$file"
echo "$base"

#!/usr/bin/env bash
#
# scripts/setup.sh — install or upgrade P-3 (Fenix) in the current repo
#
# Usage:
#   ./scripts/setup.sh [kit.zip] [--skip PATH | --replace PATH | --skip-all | --replace-all]
#                      [--old-claude keep|skip] [--old-sections keep|drop]
#
# Run from your repo root. Adds Fenix files next to yours; see
# claude-hooks/fx-kit.py for the rules. Safe to re-run.

set -euo pipefail

FENIX_VERSION="5.0.0"
KIT_NAME="p3-fenix-${FENIX_VERSION}"

fail() { printf '✗ %s\n' "$1" >&2; exit 1; }

ZIP_PATH="$HOME/Downloads/${KIT_NAME}.zip"
if [[ $# -gt 0 && "$1" != --* ]]; then ZIP_PATH="$1"; shift; fi

command -v python3 >/dev/null 2>&1 || fail "python3 not installed"

# Prefer the extracted kit that contains this script; otherwise unzip.
KIT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -f "$KIT_DIR/fenix-files.txt" ]]; then
  [[ -f "$ZIP_PATH" ]] || fail "Zip not found: $ZIP_PATH (a source checkout needs build/make-zip.sh first)"
  command -v unzip >/dev/null 2>&1 || fail "unzip not installed"
  TMP_DIR="$(mktemp -d -t fenix-setup-XXXXXX)"
  trap 'rm -rf "$TMP_DIR"' EXIT
  unzip -q "$ZIP_PATH" -d "$TMP_DIR"
  KIT_DIR="$TMP_DIR/$KIT_NAME"
  [[ -f "$KIT_DIR/fenix-files.txt" ]] || fail "Kit looks malformed: fenix-files.txt not found"
fi

git rev-parse --git-dir >/dev/null 2>&1 || echo "⚠ Not a git repo: /fx-task needs one."

python3 -I "$KIT_DIR/claude-hooks/fx-kit.py" install --kit "$KIT_DIR" --repo "$(pwd)" "$@"

echo "Next: open Claude Code here and run /fx-init (or /clear if it is already open)."

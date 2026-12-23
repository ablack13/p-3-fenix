#!/usr/bin/env bash
# Run right before every worker dispatch: fx-dispatch.sh tasks/<id>
# Prints "recover" when the previous worker left no log newer than its dispatch
# (it died), otherwise "clean". Then marks this dispatch.
set -euo pipefail

dir="${1:-}"
[[ -d "$dir" ]] || { echo "fx-dispatch: no such task folder: $dir" >&2; exit 1; }

state=clean
# -nt is false for a missing log. Same-second writes count as not newer, which
# only costs the worker an extra look at the diff.
if [[ -f "$dir/.dispatched" && ! "$dir/worker-log.md" -nt "$dir/.dispatched" ]]; then
  state=recover
fi
touch "$dir/.dispatched"
echo "$state"

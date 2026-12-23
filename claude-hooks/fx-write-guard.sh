#!/usr/bin/env bash
# PreToolUse hook: allow Edit/Write only on tasks/<id>/<file named in $1>.
# Exit 2 blocks the call. Fails closed.
FENIX_GUARD_FILE="${1:-}" python3 -I -c '
import json, os, sys

own = os.environ.get("FENIX_GUARD_FILE", "")
try:
    data = json.load(sys.stdin)
    path = data["tool_input"]["file_path"]
    root = os.path.realpath(os.environ.get("CLAUDE_PROJECT_DIR") or data["cwd"])
    full = os.path.realpath(os.path.join(root, path))
    parts = os.path.relpath(full, root).split(os.sep)
    ok = bool(own) and len(parts) == 3 and parts[0] == "tasks" and parts[2] == own
except Exception:
    ok = False
sys.exit(0 if ok else 1)
' && exit 0
echo "Blocked: this agent may only write tasks/<id>/${1:-?}" >&2
exit 2

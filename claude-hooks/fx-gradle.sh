#!/usr/bin/env bash
# Runs compile and test Gradle tasks only, so it can be allowed without a prompt.
# Full output goes to a log outside the repo; errors and the summary are printed.
# Usage: fx-gradle.sh <task>... [--tests <filter>]
#        fx-gradle.sh help --task <task> | projects
# Gradle still runs whatever the build files and tests contain: not a sandbox.
set -euo pipefail

refuse() { echo "fx-gradle: refused '$1' (compile, test, help and projects only)" >&2; exit 2; }

allowed_task() {
  local name="${1##*:}"
  case "$name" in
    publish*|upload*|deploy*|release*) return 1 ;;
  esac
  [[ "$name" =~ ^(help|projects|test|allTests|compile[A-Za-z0-9]*|test[A-Za-z0-9]*UnitTest|[a-z][A-Za-z0-9]*Test)$ ]]
}

[[ $# -gt 0 ]] || refuse "(no task)"

value_for=""
tasks=0
for arg in "$@"; do
  if [[ -n "$value_for" ]]; then value_for=""; continue; fi
  case "$arg" in
    --tests|--task) value_for="$arg" ;;
    --continue|--rerun|--offline|--stacktrace|-q) ;;
    -*) refuse "$arg" ;;
    *) allowed_task "$arg" || refuse "$arg"; tasks=$((tasks + 1)) ;;
  esac
done
[[ $tasks -gt 0 ]] || refuse "(no task)"
[[ -x ./gradlew ]] || { echo "fx-gradle: no ./gradlew in $(pwd)" >&2; exit 2; }

log="$(mktemp "${TMPDIR:-/tmp}/fx-gradle.XXXXXX")"
code=0
./gradlew --console=plain "$@" >"$log" 2>&1 || code=$?

if [[ "${1}" == "help" || "${1}" == "projects" ]]; then
  tail -n 40 "$log"
else
  grep -E '^(e:|w: .*error|FAILURE|BUILD )|FAILED|What went wrong|Tests completed' "$log" | head -n 60 || true
  [[ $code -eq 0 ]] || tail -n 20 "$log"
fi
echo "fx-gradle: exit $code, log $log"
exit $code

#!/usr/bin/env bash
# Runs compile and test Gradle tasks only, so it can be allowed without a prompt.
# Full output goes to a log under .git/; errors and the summary are printed.
# Usage: fx-gradle.sh [-C <worktree>] <task>... [--tests <filter>]
#        fx-gradle.sh help --task <task> | projects
# Gradle still runs whatever the build files and tests contain: not a sandbox.
set -euo pipefail

refuse() { echo "fx-gradle: refused '$1' (compile, test, help and projects only)" >&2; exit 2; }

allowed_task() {
  local name="${1##*:}"
  # An allowlist: Gradle expands abbreviations, so "pubTest" would publish, and
  # connected*/install*/uninstall* tasks act on devices.
  [[ "$name" =~ ^(help|projects|test|allTests|compile[A-Za-z0-9]*|test[A-Za-z0-9]*UnitTest|(jvm|js|desktop|wasmJs|wasmWasi|ios[A-Za-z0-9]*|macos[A-Za-z0-9]*|linux[A-Za-z0-9]*|mingw[A-Za-z0-9]*)Test)$ ]]
}

# -C runs in another worktree of this repository, nowhere else.
common_dir() { (cd "$1" && cd "$(git rev-parse --git-common-dir)" && pwd -P); }
dir=""
if [[ "${1:-}" == "-C" ]]; then
  dir="${2:-}"
  here="$(common_dir . 2>/dev/null)" || here=""
  [[ -n "$here" && -d "$dir" && "$(common_dir "$dir" 2>/dev/null)" == "$here" &&
     "$(cd "$dir" && pwd -P)" == "$(cd "$dir" && git rev-parse --show-toplevel)" ]] || refuse "-C $dir"
  shift 2
fi

[[ $# -gt 0 ]] || refuse "(no task)"

value_for=""
tasks=0
for arg in "$@"; do
  if [[ -n "$value_for" ]]; then
    [[ "$arg" != -* ]] || refuse "$value_for $arg"
    value_for=""; continue
  fi
  case "$arg" in
    --tests|--task) value_for="$arg" ;;
    --continue|--rerun|--offline|--stacktrace|-q) ;;
    -*) refuse "$arg" ;;
    *) allowed_task "$arg" || refuse "$arg"; tasks=$((tasks + 1)) ;;
  esac
done
[[ $tasks -gt 0 ]] || refuse "(no task)"
# Logs live inside .git: readable without a prompt, never part of a diff.
logs="$(git rev-parse --absolute-git-dir 2>/dev/null || echo "${TMPDIR:-/tmp}")/fx-gradle"
mkdir -p "$logs"
find "$logs" -type f -mtime +1 -delete 2>/dev/null || true
log="$(mktemp "$logs/log.XXXXXX")"

[[ -z "$dir" ]] || cd "$dir"
[[ -x ./gradlew ]] || { echo "fx-gradle: no ./gradlew in $(pwd)" >&2; exit 2; }
code=0
./gradlew --console=plain "$@" >"$log" 2>&1 || code=$?

if [[ "${1}" == "projects" ]]; then
  cat "$log"
elif [[ "${1}" == "help" ]]; then
  tail -n 40 "$log"
else
  grep -E '^(e:|w: .*error|FAILURE|BUILD )|FAILED|What went wrong|Tests completed' "$log" | head -n 60 || true
  [[ $code -eq 0 ]] || tail -n 20 "$log"
fi
echo "fx-gradle: exit $code, log $log"
exit $code

#!/usr/bin/env bash
# Runs compile, test and check Gradle tasks only, so it can be allowed without a prompt.
# Full output goes to a log under .git/; errors and the summary are printed.
# Usage: fx-gradle.sh [-C <worktree>] <task>... [--tests <filter>]
#        fx-gradle.sh help --task <task> | projects
# A task name runs only if it is exact, not a Gradle abbreviation.
# Gradle still runs whatever the build files and tests contain: not a sandbox.
set -euo pipefail

refuse() { echo "fx-gradle: refused '$1' (compile, test, check, help and projects only)" >&2; exit 2; }

allowed_task() {
  local name="${1##*:}"
  case "$name" in
    # these act on devices or publish
    publish*|upload*|deploy*|release*|install*|uninstall*|connected*|device*|*AndroidTest) return 1 ;;
    # these rewrite sources or baselines, or publish under a lint/verify name
    lintFix*|detektGenerate*|*Baseline*|*Format*|*Publish*|*Upload*|*Deploy*) return 1 ;;
  esac
  [[ "$name" =~ ^(help|projects|test|allTests|compile[A-Z][A-Za-z0-9]*|[a-z][A-Za-z0-9]*Test)$ ]] ||
  [[ "$name" =~ ^(link[A-Za-z0-9]*Framework[A-Za-z0-9]*|detekt([A-Z][A-Za-z0-9]*)?|lint([A-Z][A-Za-z0-9]*)?|ktlintCheck|verify[A-Za-z0-9]*Migration)$ ]]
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
names=()
for arg in "$@"; do
  if [[ -n "$value_for" ]]; then
    [[ "$arg" != -* ]] || refuse "$value_for $arg"
    value_for=""; continue
  fi
  case "$arg" in
    --tests|--task) value_for="$arg" ;;
    --continue|--rerun|--offline|--stacktrace|-q) ;;
    -*) refuse "$arg" ;;
    *) allowed_task "$arg" || refuse "$arg"; tasks=$((tasks + 1))
       [[ "$arg" == help || "$arg" == projects ]] || names+=("$arg") ;;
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
# Gradle expands abbreviations ("iosTest" can run "iosTestFlightUpload"). This
# init script compares the requested names with the resolved task graph and fails
# the build before any task runs, in the same Gradle start. The file keeps one
# path and content so the configuration cache can be reused.
check=()
if [[ ${#names[@]} -gt 0 ]]; then
  cat >"$logs/exact-names.gradle" <<'GRADLE'
// Runs in the root build and in every included one: each checks the names that are its own.
gradle.taskGraph.whenReady { graph ->
    def root = gradle
    while (root.parent != null) root = root.parent
    def included = root.includedBuilds
    def mine = null
    if (gradle.parent != null) {
        def dir = gradle.rootProject.projectDir.canonicalFile
        mine = included.find { it.projectDir.canonicalFile == dir }?.name
        if (mine == null) return   // buildSrc and the like can't be named on the command line
    }
    def ran = graph.allTasks.findAll { it.project.gradle.is(gradle) }
    def skipValue = false
    def wrong = root.startParameter.taskNames.findAll { name ->
        if (skipValue) { skipValue = false; return false }
        if (name == '--tests' || name == '--task') { skipValue = true; return false }
        if (name.startsWith('-') || name == 'help' || name == 'projects') return false
        if (!name.contains(':')) return mine == null && !ran.any { it.name == name }
        def parts = name.split(':').findAll { it }
        def owner = included.any { it.name == parts[0] } ? parts[0] : null
        if (owner != mine) return false
        return !graph.hasTask(':' + (owner ? parts.drop(1) : parts).join(':'))
    }
    if (wrong) throw new GradleException("FX_REFUSED ${wrong.join(' ')} (not an exact task name)")
}
GRADLE
  check=(--init-script "$logs/exact-names.gradle")
fi

code=0
# (the ${check[@]+...} form: bash 3.2 rejects an empty array under set -u)
./gradlew --console=plain ${check[@]+"${check[@]}"} "$@" >"$log" 2>&1 || code=$?

if [[ $code -ne 0 ]] && grep -q 'FX_REFUSED ' "$log"; then
  name="$(sed -n 's/.*FX_REFUSED \(.*\) (not an exact.*/\1/p' "$log" | head -n 1)"
  refuse "$name (not an exact task name)"
fi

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

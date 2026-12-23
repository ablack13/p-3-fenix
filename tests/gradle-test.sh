#!/usr/bin/env bash
# The Gradle wrapper against real Gradle: exact task names only.
#   tests/gradle-test.sh <dir with gradlew + gradle/wrapper> [...]
set -uo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
[[ $# -gt 0 ]] || { echo "usage: $0 <gradle-wrapper-dir>..." >&2; exit 2; }
W="$(mktemp -d /tmp/fenix-gradle.XXXXXX)"
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0

# expect <exit code> <tasks that must have run, or -> <wrapper args...>
expect() {
  local want="$1" ran="$2" out code=0; shift 2
  rm -f ran.txt
  out="$(/bin/bash "$SRC/claude-hooks/fx-gradle.sh" "$@" 2>&1)" || code=$?
  local got; got="$(sort ran.txt 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
  if [[ $code == "$want" && "${got:--}" == "$ran" ]]; then PASS=$((PASS+1))
  else FAIL=$((FAIL+1)); printf 'FAIL: %s -> exit %s ran [%s], wanted %s [%s]\n%s\n' "$*" "$code" "$got" "$want" "$ran" "$out" | head -20; fi
}

n=0
for wrapper in "$@"; do
  for cache in false true; do
    n=$((n+1)); P="$W/p$n"; mkdir -p "$P/app" "$P/lib"; cp -R "$wrapper/gradlew" "$wrapper/gradle" "$P/"; cd "$P"
    printf 'include("app", "lib")\nincludeBuild("inc")\n' > settings.gradle.kts
    mkdir -p inc/core; echo 'include("core")' > inc/settings.gradle.kts
    cat > inc/build.gradle.kts <<'KTS'
subprojects {
    listOf("test", "iosTestFlightUpload", "detektMain").forEach { name ->
        tasks.register(name) {
            val out = rootDir.resolve("../ran.txt")
            val id = ":inc" + path
            doLast { out.appendText(id + "\n") }
        }
    }
}
KTS
    echo "org.gradle.configuration-cache=$cache" > gradle.properties
    cat > build.gradle.kts <<'KTS'
subprojects {
    fun mark(name: String) = tasks.register(name) {
        val out = rootProject.layout.projectDirectory.file("ran.txt").asFile
        val id = path
        doLast { out.appendText(id + "\n") }
    }
    if (name == "app") {
        listOf("test", "publishTestReleaseToMaven", "iosTestFlightUpload", "jvmTestReportPublish", "lintDebug", "detekt").forEach { mark(it) }
    } else {
        listOf("test", "testFlightUpload").forEach { mark(it) }
    }
}
KTS
    git init -q
    echo "== $(sed -n 's/.*gradle-\(.*\)-bin.*/\1/p' gradle/wrapper/gradle-wrapper.properties), configuration cache $cache"
    for pass in first second; do   # second pass reuses a stored configuration
      expect 0 ":app:test :lib:test" test
      expect 0 ":app:test" :app:test
      expect 0 ":app:detekt :app:lintDebug" lintDebug detekt
      expect 0 ":lib:test" lib:test
      expect 0 ":inc:core:test" :inc:core:test
      expect 0 ":inc:core:detektMain :lib:test" inc:core:detektMain lib:test
    done
    expect 2 - pubTest
    expect 2 - iosTest
    expect 2 - jvmTest
    expect 2 - :app:iosTest
    expect 2 - test iosTest                  # one bad name stops the good one too
    expect 2 - :app:test jvmTest --continue
    expect 2 - :inc:core:iosTest               # abbreviation inside an included build
    expect 2 - :lib:test :inc:core:iosTest     # nothing runs in either build
    expect 2 - :inc:cor:test                   # abbreviated project
    expect 2 - :in:core:test                   # abbreviated build
    expect 1 - :inc:core:noSuchTest
    expect 1 - noSuchTest
    expect 0 - help --task :app:test
    expect 0 - projects
    ./gradlew --stop >/dev/null 2>&1
  done
done
echo "passed: $PASS  failed: $FAIL"
(( FAIL == 0 ))

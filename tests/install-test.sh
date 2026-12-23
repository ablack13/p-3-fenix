#!/usr/bin/env bash
# Install, upgrade, migration and uninstall tests. Temp repos only.
#   tests/install-test.sh            (needs tags 3.2.0 and 4.0.0, git, python3, zip, rsync)
set -uo pipefail

SRC="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d /tmp/fenix-test.XXXXXX)"
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok()    { PASS=$((PASS+1)); }
bad()   { FAIL=$((FAIL+1)); printf 'FAIL: %s\n' "$1"; }
check() { local m="$1"; shift; if "$@" >/dev/null 2>&1; then ok; else bad "$m"; fi; }
nocheck() { local m="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$m"; else ok; fi; }
has()   { grep -qF -- "$2" "$1"; }
g()     { git -c user.name=t -c user.email=t@t "$@"; }
tree()  { (cd "$1" && find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 shasum; find . -path ./.git -prune -o -type d -print | sort); }

VER="$(sed -nE 's/^FENIX_VERSION="([^"]+)"/\1/p' "$SRC/scripts/setup.sh")"

# --- kits -------------------------------------------------------------------
# New kit, built from a copy of the working tree (tracked + new files).
mkdir -p "$W/src"; (cd "$SRC" && git ls-files -co --exclude-standard -z | while IFS= read -r -d '' f; do
  [[ -f "$f" && "$f" != *prompt* ]] && printf '%s\0' "$f"; done | rsync -a --from0 --files-from=- ./ "$W/src/")
(cd "$W/src" && git init -q && git add -A && g commit -qm src && /bin/bash build/make-zip.sh >"$W/build.log" 2>&1) || { cat "$W/build.log"; exit 1; }
KIT="$W/src/dist/p3-fenix-$VER"
for t in 3.2.0 4.0.0; do mkdir -p "$W/old"; git -C "$SRC" archive --prefix="p3-fenix-$t/" "refs/tags/$t" | tar -x -C "$W/old"; done

newrepo() { local d="$W/r/$1"; rm -rf "$d"; mkdir -p "$d"; (cd "$d" && git init -q && echo code > App.kt && git add -A && g commit -qm init); echo "$d"; }
KEEP=(--old-claude keep --old-sections keep)   # answers to the migration questions
install() { local d="$1"; shift; (cd "$d" && /bin/bash "$KIT/scripts/setup.sh" "${KEEP[@]}" "$@" >"$W/last.log" 2>&1); }
ask()     { local d="$1"; shift; (cd "$d" && /bin/bash "$KIT/scripts/setup.sh" "$@" >"$W/last.log" 2>&1); }
old()     { (cd "$2" && /bin/bash "$W/old/p3-fenix-$1/scripts/setup.sh" >"$W/old.log" 2>&1) || bad "old $1 setup failed"; }
kitcmd()  { (cd "$1" && shift && python3 -I .claude/hooks/fx-kit.py "$@" >"$W/last.log" 2>&1); }

unchanged() { local d="$1"; shift; tree "$d" > "$W/a"; nocheck "should refuse: $*" "$@"; tree "$d" > "$W/b"; check "refused but changed: $*" cmp "$W/a" "$W/b"; }

# --- fresh ------------------------------------------------------------------
echo "== fresh: empty repo"
d=$(newrepo empty); check "install" install "$d"
check "list written" test -f "$d/docs-meta/fenix-files.txt"
check "no manifest" test ! -e "$d/.fenix-manifest.json"
check "hook executable" test -x "$d/.claude/hooks/fx-gradle.sh"
check "info rendered" has "$d/docs/info.md" "> empty —"
kitcmd "$d" status; check "status clean" has "$W/last.log" "0 changed, 0 missing"

echo "== fresh: existing user files"
d=$(newrepo mine); mkdir -p "$d/.claude/commands" "$d/.claude/agents"
printf '# Mine\n\nmy rule\n' > "$d/CLAUDE.md"; echo "agents doc" > "$d/AGENTS.md"
echo '{"permissions":{"deny":["Read(secret)"]}}' > "$d/.claude/settings.json"
echo "my cmd" > "$d/.claude/commands/deploy.md"
check "install" install "$d"
check "user text kept" has "$d/CLAUDE.md" "my rule"
check "block added" has "$d/CLAUDE.md" "FENIX:BEGIN"
check "map added" has "$d/CLAUDE.md" "FENIX:MAP:END"
check "AGENTS imported" has "$d/CLAUDE.md" "@AGENTS.md"
check "settings untouched" has "$d/.claude/settings.json" "Read(secret)"
check "command untouched" has "$d/.claude/commands/deploy.md" "my cmd"
check "CLAUDE.md backed up" has "$d/_claude_backup/$VER-upgrade/CLAUDE.md" "my rule"
check "backup ignored" has "$d/.gitignore" "_claude_backup/"
tree "$d" > "$W/a"; check "re-run" install "$d"; tree "$d" > "$W/b"
check "re-run changes nothing" cmp "$W/a" "$W/b"

echo "== fresh: name conflicts"
d=$(newrepo clash); mkdir -p "$d/.claude/commands" "$d/.claude/agents"
echo "my task" > "$d/.claude/commands/fx-task.md"
printf -- '---\nname: tester\n---\nmine\n' > "$d/.claude/agents/qa.md"
tree "$d" > "$W/a"; nocheck "stops" install "$d"; tree "$d" > "$W/b"
check "nothing changed" cmp "$W/a" "$W/b"
check "lists command" has "$W/last.log" ".claude/commands/fx-task.md"
check "lists agent name" has "$W/last.log" ".claude/agents/qa.md"
check "skip + replace" install "$d" --skip .claude/commands/fx-task.md --replace .claude/agents/qa.md
check "skipped stays" has "$d/.claude/commands/fx-task.md" "my task"
check "replaced is backed up" has "$d/_claude_backup/$VER-upgrade/.claude/agents/qa.md" "mine"
kitcmd "$d" uninstall --apply; check "skipped survives uninstall" has "$d/.claude/commands/fx-task.md" "my task"

echo "== fresh: '&' and backslash in directory name"
d=$(newrepo 'a&b\c'); check "install" install "$d"
check "name in CLAUDE.md" has "$d/CLAUDE.md" '# a&b\c'
check "name in info.md" has "$d/docs/info.md" '> a&b\c —'

# --- the old bug ------------------------------------------------------------
echo "== old bug: 3.2.0 -> 4.0.0 interrupted, re-run"
d=$(newrepo bug); old 3.2.0 "$d"; echo "MY EDIT" >> "$d/CLAUDE.md"
chmod 000 "$W/old/p3-fenix-4.0.0/claude-commands/fx-info.md"   # cp fails here, after CLAUDE.md was replaced
(cd "$d" && /bin/bash "$W/old/p3-fenix-4.0.0/scripts/setup.sh" >"$W/old.log" 2>&1) && bad "4.0.0 should have failed midway"
chmod 644 "$W/old/p3-fenix-4.0.0/claude-commands/fx-info.md"
old 4.0.0 "$d"
if grep -rqF "MY EDIT" "$d"; then bad "4.0.0 did not lose the edit (bug not reproduced)"; else ok; echo "   reproduced: 4.0.0 loses the edit"; fi

# --- migrations -------------------------------------------------------------
prepare() { # prepare <version> <name> <edits:0|1>
  local d; d=$(newrepo "$2")
  mkdir -p "$d/.claude/commands" "$d/.claude/agents"
  printf '# Mine\n\nORIGINAL-CLAUDE\n' > "$d/CLAUDE.md"
  echo '{"permissions":{"deny":["Read(secret)"]},"hooks":{"Stop":[{"x":1}]}}' > "$d/.claude/settings.json"
  echo "USER-CMD" > "$d/.claude/commands/deploy.md"; echo "USER-AGENT" > "$d/.claude/agents/helper.md"
  old "$1" "$d"
  if [[ $3 == 1 ]]; then
    printf '\n## My notes\n\nEDIT-CLAUDE\n' >> "$d/CLAUDE.md"
    echo "EDIT-INFO" >> "$d/docs/info.md"
    echo "EDIT-AGENTRULES" >> "$d/.claude/agents/worker-rules.md"
    echo "EDIT-AGENT" >> "$d/.claude/agents/tester.md"
    echo "EDIT-RUNBOOK" >> "$d/docs-meta/runbook.md"
    mkdir -p "$d/tasks/old"; echo "EDIT-TASK" > "$d/tasks/old/task.md"
    echo '{"permissions":{"allow":["Bash(EDIT-LOCAL)"]}}' > "$d/.claude/settings.local.json"
    [[ $1 == 4.0.0 ]] && { sed -i '' 's/^<!-- Filled by \/fx-init: task-type.*/- EDIT-MAP: `App.kt`/' "$d/CLAUDE.md"; echo "EDIT-RULE" >> "$d/.claude/rules/git-workflow.md"; echo "EDIT-CONV" >> "$d/.claude/rules/fenix-conventions.md"; }
    [[ $1 == 3.2.0 ]] && echo "EDIT-STYLE" >> "$d/docs/STYLE.md"
  fi
  return 0
}
survive() { # survive <dir> <version> <edits>
  local d="$1" m
  for m in ORIGINAL-CLAUDE USER-CMD USER-AGENT; do check "$m lost" grep -rqF "$m" "$d"; done
  check "original text live" has "$d/CLAUDE.md" ORIGINAL-CLAUDE
  check "command live" has "$d/.claude/commands/deploy.md" USER-CMD
  check "agent live" has "$d/.claude/agents/helper.md" USER-AGENT
  check "deny live" has "$d/.claude/settings.json" 'Read(secret)'
  check "hook live" has "$d/.claude/settings.json" '"Stop"'
  check "manifest archived" test ! -e "$d/.fenix-manifest.json"
  check "manifest kept" test -f "$d/_claude_backup/$VER-upgrade/.fenix-manifest.json"
  check "list written" test -f "$d/docs-meta/fenix-files.txt"
  check "one block" test "$(grep -c 'FENIX:BEGIN' "$d/CLAUDE.md")" = 1
  check "one map" test "$(grep -c 'FENIX:MAP:END' "$d/CLAUDE.md")" = 1
  check "one restore" test "$(grep -c 'ORIGINAL-CLAUDE' "$d/CLAUDE.md")" = 1
  kitcmd "$d" status; check "no kit file missing" has "$W/last.log" "0 missing"
  if [[ $3 == 1 ]]; then
    for m in EDIT-CLAUDE EDIT-INFO EDIT-AGENTRULES EDIT-AGENT EDIT-RUNBOOK EDIT-TASK EDIT-LOCAL; do check "$m lost" grep -rqF "$m" "$d"; done
    check "notes live" has "$d/CLAUDE.md" EDIT-CLAUDE
    check "info live" has "$d/docs/info.md" EDIT-INFO
    check "agent rules live" has "$d/.claude/agents/worker-rules.md" EDIT-AGENTRULES
    check "new agent rules beside" test -f "$d/.claude/agents/worker-rules.md.new"
    check "task live" has "$d/tasks/old/task.md" EDIT-TASK
    if [[ $2 == 4.0.0 ]]; then
      check "map live" has "$d/CLAUDE.md" EDIT-MAP
      check "git rule live" has "$d/.claude/rules/git-workflow.md" EDIT-RULE
      check "edited conventions live" has "$d/.claude/rules/fenix-conventions.md" EDIT-CONV
    else
      check "style archived" grep -rqF EDIT-STYLE "$d/_claude_backup"
    fi
  elif [[ $2 == 4.0.0 ]]; then
    check "conventions retired" test ! -e "$d/.claude/rules/fenix-conventions.md"
  else
    check "old agents gone" test ! -e "$d/.claude/agents/module-auditor.md"
    check "old command gone" test ! -e "$d/.claude/commands/fx-doc.md"
    check "old routing gone" bash -c "! grep -q 'task-router' '$d/CLAUDE.md'"
  fi
}
for v in 3.2.0 4.0.0; do
  for e in 0 1; do
    echo "== migrate $v edits=$e"
    prepare "$v" "m$v-$e" "$e"; d="$W/r/m$v-$e"
    check "migrate" install "$d"; survive "$d" "$v" "$e"
    tree "$d" > "$W/a"; install "$d"; tree "$d" > "$W/b"; check "re-run changes nothing" cmp "$W/a" "$W/b"
  done
  echo "== migrate $v interrupted at every step"
  prepare "$v" "base$v" 1; base="$W/r/base$v"
  for manifest in kept gone; do
    n=0
    while :; do
      d="$W/r/int"; rm -rf "$d"; cp -R "$base" "$d"
      if (cd "$d" && FENIX_FAIL_AFTER=$n /bin/bash "$KIT/scripts/setup.sh" "${KEEP[@]}" >"$W/int.log" 2>&1); then break; fi
      grep -q FENIX_FAIL_AFTER "$W/int.log" || { bad "step $n: unexpected failure"; tail -5 "$W/int.log"; break; }
      if [[ $manifest == gone ]]; then
        # no manifest left to read: must still finish, or change nothing and say so
        rm -f "$d/.fenix-manifest.json"
      fi
      before=$FAIL
      if install "$d"; then
        if [[ $manifest == kept ]]; then survive "$d" "$v" 1
        else for m in ORIGINAL-CLAUDE USER-CMD EDIT-CLAUDE EDIT-AGENT EDIT-AGENTRULES EDIT-TASK EDIT-RUNBOOK; do check "$m lost" grep -rqF "$m" "$d"; done; fi
      else bad "re-run failed"; tail -5 "$W/last.log"; fi
      (( FAIL > before )) && { echo "   ^ $v, manifest $manifest, interrupted before change $n"; break; }
      n=$((n+1)); (( n > 200 )) && { bad "runaway"; break; }
    done
    echo "   manifest $manifest: $n interruption points"
  done
  for how in missing broken; do
    echo "== migrate $v with $how manifest"
    prepare "$v" "nm$v-$how" 1; d="$W/r/nm$v-$how"
    if [[ $how == missing ]]; then rm "$d/.fenix-manifest.json"; else echo '{oops' > "$d/.fenix-manifest.json"; fi
    check "migrate" install "$d"
    check "detected $v" has "$W/last.log" "migrate: $v"
    for m in ORIGINAL-CLAUDE USER-CMD EDIT-CLAUDE EDIT-AGENT EDIT-INFO; do check "$m lost" grep -rqF "$m" "$d"; done
    check "command live without manifest" has "$d/.claude/commands/deploy.md" USER-CMD
    check "original text live without manifest" has "$d/CLAUDE.md" ORIGINAL-CLAUDE
  done
done
echo "== migration asks about old CLAUDE.md text"
prepare 4.0.0 ask 1; d="$W/r/ask"
printf '\nRead shared-documentation/gone.md first. OLD-ONLY\n' >> "$d/_claude_backup/CLAUDE.md"
awk '{print} /^## Context system/{print "\nEDIT-SECTION"}' "$d/CLAUDE.md" > "$W/c" && cp "$W/c" "$d/CLAUDE.md"
unchanged "$d" ask "$d"
check "asks about old text" has "$W/last.log" "--old-claude keep"
check "names a missing file" has "$W/last.log" "shared-documentation/gone.md"
check "asks about edited sections" has "$W/last.log" "## Context system"
unchanged "$d" ask "$d" --old-claude skip
nocheck "answered question not repeated" has "$W/last.log" "--old-claude keep"
cp -R "$d" "$W/r/ask-keep"
check "skip and drop" ask "$d" --old-claude skip --old-sections drop
nocheck "old text not added" has "$d/CLAUDE.md" OLD-ONLY
check "old text still backed up" has "$d/_claude_backup/CLAUDE.md" OLD-ONLY
nocheck "edited section removed" has "$d/CLAUDE.md" EDIT-SECTION
check "removed section recoverable" has "$d/_claude_backup/$VER-upgrade/CLAUDE.md" EDIT-SECTION
check "own notes kept" has "$d/CLAUDE.md" EDIT-CLAUDE
d="$W/r/ask-keep"; check "keep both" ask "$d" --old-claude keep --old-sections keep
check "old text added" has "$d/CLAUDE.md" OLD-ONLY
check "edited section kept" has "$d/CLAUDE.md" EDIT-SECTION

echo "== a rebuilt kit of the same version is installed"
cp -R "$KIT" "$W/rebuilt"; echo REBUILT >> "$W/rebuilt/runbook.md"
python3 -I "$W/rebuilt/claude-hooks/fx-kit.py" list --kit "$W/rebuilt" --version "$VER" > "$W/rebuilt/fenix-files.txt"
d=$(newrepo rebuilt); install "$d"; check "installs" bash -c "cd '$d' && /bin/bash '$W/rebuilt/scripts/setup.sh'"
check "new content arrives" has "$d/docs-meta/runbook.md" REBUILT

echo "== re-run of a migration that skipped the old CLAUDE.md"
prepare 4.0.0 skipbase 0; printf '\nOLD-ONLY\n' >> "$W/r/skipbase/_claude_backup/CLAUDE.md"
n=0
while :; do
  d="$W/r/skipint"; rm -rf "$d"; cp -R "$W/r/skipbase" "$d"
  if (cd "$d" && FENIX_FAIL_AFTER=$n /bin/bash "$KIT/scripts/setup.sh" --old-claude skip >"$W/int.log" 2>&1); then break; fi
  before=$FAIL
  if has "$d/CLAUDE.md" FENIX:BEGIN; then
    check "re-run without the flag ($n)" ask "$d"
    nocheck "old text stays out ($n)" has "$d/CLAUDE.md" OLD-ONLY
  else
    nocheck "asks again ($n)" ask "$d"; check "question ($n)" has "$W/last.log" "--old-claude keep"
  fi
  (( FAIL > before )) && break
  n=$((n+1)); (( n > 200 )) && { bad "runaway"; break; }
done

echo "== unknown install"
d=$(newrepo unknown); mkdir -p "$d/.claude/commands"; echo x > "$d/.claude/commands/fx-task.md"; echo '{' > "$d/.fenix-manifest.json"
tree "$d" > "$W/a"; nocheck "refuses" install "$d"; tree "$d" > "$W/b"; check "nothing changed" cmp "$W/a" "$W/b"
echo "== 3.1.0 refused"
d=$(newrepo v31); echo '{"fenix_version":"3.1.0","actions":[]}' > "$d/.fenix-manifest.json"
nocheck "refuses" install "$d"; check "says go through 3.2.0" has "$W/last.log" "3.2.0 first"

# --- future upgrade ---------------------------------------------------------
echo "== $VER -> 9.9.9 adds, changes, removes"
cp -R "$KIT" "$W/next"
echo "# new" > "$W/next/claude-hooks/fx-new.sh"
echo "changed runbook" >> "$W/next/runbook.md"
echo "changed rules" >> "$W/next/claude-agents/tester-rules.md"
rm "$W/next/claude-commands/fx-agent.md"
python3 -I "$W/next/claude-hooks/fx-kit.py" list --kit "$W/next" --version 9.9.9 > "$W/next/fenix-files.txt"
for e in 0 1; do
  d=$(newrepo "up$e"); install "$d"; printf '\nMY-NOTE\n' >> "$d/CLAUDE.md"
  if [[ $e == 1 ]]; then echo EDIT-RB >> "$d/docs-meta/runbook.md"; echo EDIT-AG >> "$d/.claude/commands/fx-agent.md"; echo EDIT-TR >> "$d/.claude/agents/tester-rules.md"; echo EDIT-WR >> "$d/.claude/agents/worker-rules.md"; fi
  check "upgrade" bash -c "cd '$d' && /bin/bash '$W/next/scripts/setup.sh'"
  check "added" test -f "$d/.claude/hooks/fx-new.sh"
  check "removed" test ! -e "$d/.claude/commands/fx-agent.md"
  check "note kept" has "$d/CLAUDE.md" MY-NOTE
  check "version" grep -qx 9.9.9 "$d/docs-meta/fenix-files.txt"
  if [[ $e == 0 ]]; then
    check "changed" has "$d/docs-meta/runbook.md" "changed runbook"
    check "no backups needed" test ! -e "$d/_claude_backup"
  else
    check "edited file updated" has "$d/docs-meta/runbook.md" "changed runbook"
    check "edit backed up" has "$d/_claude_backup/9.9.9-upgrade/docs-meta/runbook.md" EDIT-RB
    check "removed edit backed up" has "$d/_claude_backup/9.9.9-upgrade/.claude/commands/fx-agent.md" EDIT-AG
    check "tuned rules kept" has "$d/.claude/agents/tester-rules.md" EDIT-TR
    check "new rules beside" has "$d/.claude/agents/tester-rules.md.new" "changed rules"
    check "unchanged-in-kit edit kept" has "$d/.claude/agents/worker-rules.md" EDIT-WR
  fi
  nocheck "no downgrade" install "$d"
done
echo "== backups are never overwritten"
d=$(newrepo bk); printf 'one\n' > "$d/CLAUDE.md"; install "$d"
printf 'two\n' > "$d/CLAUDE.md"; rm "$d/docs-meta/fenix-files.txt"; install "$d"
check "first kept" has "$d/_claude_backup/$VER-upgrade/CLAUDE.md" one
check "second numbered" has "$d/_claude_backup/$VER-upgrade/CLAUDE.md.1" two

# --- uninstall --------------------------------------------------------------
echo "== uninstall keeps user content, reinstall works"
d=$(newrepo un); printf 'KEEP-ME\n' > "$d/CLAUDE.md"; mkdir -p "$d/.claude"; echo '{"a":1}' > "$d/.claude/settings.json"; install "$d"
echo EDIT >> "$d/docs-meta/runbook.md"; mkdir -p "$d/tasks/t1"; echo T > "$d/tasks/t1/task.md"
printf -- '---\npaths:\n  - "x/**"\n---\n<!-- fenix:generated -->\n' > "$d/.claude/rules/core.md"; echo mine > "$d/.claude/rules/own.md"
echo '{"b":2}' > "$d/.claude/settings.local.json"
tree "$d" > "$W/a"; kitcmd "$d" uninstall; tree "$d" > "$W/b"; check "preview changes nothing" cmp "$W/a" "$W/b"
check "uninstall" kitcmd "$d" uninstall --apply
check "kit removed" test ! -e "$d/.claude/commands/fx-task.md"
check "hooks dir pruned" test ! -e "$d/.claude/hooks"
check "changed kept" has "$d/docs-meta/runbook.md" EDIT
check "info kept" test -f "$d/docs/info.md"
check "task kept" test -f "$d/tasks/t1/task.md"
check "generated rule kept" test -f "$d/.claude/rules/core.md"
check "own rule kept" test -f "$d/.claude/rules/own.md"
check "settings kept" has "$d/.claude/settings.local.json" '"b"'
check "CLAUDE text kept" has "$d/CLAUDE.md" KEEP-ME
nocheck "block removed" has "$d/CLAUDE.md" FENIX:
check "reinstall" install "$d" --replace docs-meta/runbook.md
check "reinstalled" test -f "$d/.claude/commands/fx-task.md"
kitcmd "$d" uninstall --apply --remove docs/info.md --remove tasks --remove .claude/rules/core.md
check "chosen removed" test ! -e "$d/docs/info.md" -a ! -e "$d/tasks" -a ! -e "$d/.claude/rules/core.md"

echo "== uninstall with nothing of the user's"
d=$(newrepo clean); install "$d"; kitcmd "$d" uninstall --apply --remove docs/info.md --remove docs/DISCLAIMER.md --remove .claude/rules/git-workflow.md
check "CLAUDE.md gone" test ! -e "$d/CLAUDE.md"
check "only code and backup left" bash -c "cd '$d' && test \"\$(find . -path ./.git -prune -o -path ./_claude_backup -prune -o -type f ! -name .gitignore -print)\" = ./App.kt"

echo "== uninstall without list"
d=$(newrepo nolist); install "$d"; rm "$d/docs-meta/fenix-files.txt"
nocheck "stops" kitcmd "$d" uninstall --apply; check "explains restore" has "$W/last.log" "git checkout"

# --- upgrade as an installed 4.0.0 runs it ----------------------------------
echo "== /fx-init upgrade commands from 4.0.0 (curl stubbed)"
mkdir -p "$W/bin"
cat > "$W/bin/curl" <<STUB
#!/bin/bash
url=""; out=""
while [[ \$# -gt 0 ]]; do case "\$1" in -o) out="\$2"; shift ;; http*) url="\$1" ;; esac; shift; done
case "\$url" in
  *releases/latest) echo '{"tag_name":"$VER"}' ;;
  *install-online.sh) cat "$W/src/scripts/install-online.sh" ;;
  */$VER/p3-fenix-$VER.zip) cp "$W/src/dist/p3-fenix-$VER.zip" "\$out" ;;
  *) exit 22 ;;
esac
STUB
chmod +x "$W/bin/curl"
URL=https://raw.githubusercontent.com/ablack13/p-3-fenix/main/scripts/install-online.sh
for form in latest pinned; do
  prepare 4.0.0 "online-$form" 1; d="$W/r/online-$form"
  if [[ $form == latest ]]; then cmd="curl -fsSL $URL | bash -s -- ${KEEP[*]}"; else cmd="FENIX_VERSION=$VER bash -c \"\$(curl -fsSL $URL)\" x ${KEEP[*]}"; fi
  check "online upgrade ($form)" bash -c "cd '$d' && export PATH='$W/bin':\$PATH && $cmd"
  survive "$d" 4.0.0 1
done

# --- review findings ----------------------------------------------------------
ins() { python3 -c 'import sys;f,m,t=sys.argv[1:];L=open(f).read().split("\n");i=next(i for i,l in enumerate(L) if m in l);L.insert(i,t);open(f,"w").write("\n".join(L))' "$@"; }
same() { tree "$1" > "$W/a"; shift; "$@"; }

echo "== uninstall never loses CLAUDE.md text"
d=$(newrepo u1); install "$d"; printf '\n## Never push to main\n' >> "$d/CLAUDE.md"; kitcmd "$d" uninstall --apply
check "user heading kept" has "$d/CLAUDE.md" "Never push to main"
d=$(newrepo u2); install "$d"; ins "$d/CLAUDE.md" FENIX:MAP:START NOTE-ABOVE-MAP; kitcmd "$d" uninstall --apply
check "note above map kept" has "$d/CLAUDE.md" NOTE-ABOVE-MAP
d=$(newrepo u3); install "$d"; ins "$d/CLAUDE.md" 'FENIX:END' NOTE-IN-BLOCK; kitcmd "$d" uninstall --apply
check "note inside block recoverable" grep -rqF NOTE-IN-BLOCK "$d/_claude_backup"
d=$(newrepo u4); printf 'see <!-- FENIX:BEGIN in docs\nPROSE\n' > "$d/CLAUDE.md"; check "marker in prose installs" install "$d"; kitcmd "$d" uninstall --apply
check "prose kept" has "$d/CLAUDE.md" PROSE
d=$(newrepo u5); echo AGENTS-TEXT > "$d/AGENTS.md"; ln -s AGENTS.md "$d/CLAUDE.md"; install "$d"; kitcmd "$d" uninstall --apply
check "symlink stays" test -L "$d/CLAUDE.md"
check "agents text" has "$d/AGENTS.md" AGENTS-TEXT
nocheck "agents has no block" has "$d/AGENTS.md" FENIX:
d=$(newrepo u6); install "$d"; echo mine > "$d/docs-meta/runbook.md.newnotes"; echo mine > "$d/.claude/agents/worker-rules.md.new"; kitcmd "$d" uninstall --apply
check "own .newnotes kept" test -f "$d/docs-meta/runbook.md.newnotes"
check "edited .new kept" test -f "$d/.claude/agents/worker-rules.md.new"

echo "== repair and interrupted uninstall"
d=$(newrepo r1); install "$d"; rm -rf "$d/.claude"; install "$d"
check "missing kit files restored" test -f "$d/.claude/commands/fx-task.md"
for n in 1 5 14 25 28; do
  d=$(newrepo r2); install "$d"
  (cd "$d" && FENIX_FAIL_AFTER=$n python3 -I .claude/hooks/fx-kit.py uninstall --apply >"$W/last.log" 2>&1)
  install "$d"; kitcmd "$d" status; check "reinstall after uninstall stopped at $n" has "$W/last.log" "0 missing"
done

echo "== interrupted fresh install and 5.x upgrade"
for kind in fresh upgrade; do
  n=0
  while :; do
    d=$(newrepo i1); echo USER-TEXT > "$d/CLAUDE.md"; script="$KIT/scripts/setup.sh"
    if [[ $kind == upgrade ]]; then install "$d"; echo EDIT-RB >> "$d/docs-meta/runbook.md"; script="$W/next/scripts/setup.sh"; fi
    if (cd "$d" && FENIX_FAIL_AFTER=$n /bin/bash "$script" >"$W/int.log" 2>&1); then break; fi
    before=$FAIL
    check "$kind resumes ($n)" bash -c "cd '$d' && /bin/bash '$script'"
    check "$kind user text ($n)" has "$d/CLAUDE.md" USER-TEXT
    [[ $kind == upgrade ]] && check "upgrade edit ($n)" grep -rqF EDIT-RB "$d"
    (cd "$d" && python3 -I .claude/hooks/fx-kit.py status >"$W/last.log" 2>&1); check "$kind complete ($n)" has "$W/last.log" "0 missing"
    (( FAIL > before )) && break
    n=$((n+1)); (( n > 100 )) && break
  done
done

echo "== migration edge cases"
prepare 4.0.0 nobackup 1; d="$W/r/nobackup"; rm -rf "$d/_claude_backup"
unchanged "$d" install "$d"
check "explicit override" install "$d" --without-backup
prepare 4.0.0 back 0; d="$W/r/back"; install "$d"; cp "$d/_claude_backup/$VER-upgrade/.fenix-manifest.json" "$d/"; rm "$d/.claude/commands/deploy.md"; install "$d"
check "returned manifest removed" test ! -e "$d/.fenix-manifest.json"
check "returned manifest doesn't migrate again" test ! -e "$d/.claude/commands/deploy.md"
d=$(newrepo style); mkdir -p "$d/docs"; echo OWN-STYLE > "$d/docs/STYLE.md"; old 3.2.0 "$d"; install "$d"
check "user's STYLE.md stays" has "$d/docs/STYLE.md" OWN-STYLE
d=$(newrepo sweep); old 3.2.0 "$d"; mkdir -p "$d/core/docs"; echo WING > "$d/core/docs/README.md"
python3 -c 'import json,sys;p=sys.argv[1];m=json.load(open(p));m["actions"].append({"action":"create","path":"core/docs/README.md"});json.dump(m,open(p,"w"))' "$d/.fenix-manifest.json"
install "$d"; check "wing archived" has "$d/_claude_backup/$VER-upgrade/core/docs/README.md" WING; check "wing removed" test ! -e "$d/core/docs/README.md"
d=$(newrepo merge); mkdir -p "$d/.claude/commands"; echo '{"model":"old","permissions":{"allow":["Bash(OLD-ALLOW)"]}}' > "$d/.claude/settings.json"; echo OLD-CMD > "$d/.claude/commands/deploy.md"
old 4.0.0 "$d"; echo '{"model":"live","permissions":{"deny":["Read(NEW)"]}}' > "$d/.claude/settings.json"; echo LIVE-CMD > "$d/.claude/commands/deploy.md"
printf -- '---\nname: "worker"\n---\nmine\n' > "$d/_claude_backup/.claude/dev.md"; mkdir -p "$d/_claude_backup/.claude/agents"; mv "$d/_claude_backup/.claude/dev.md" "$d/_claude_backup/.claude/agents/dev.md"
install "$d"
for m in OLD-ALLOW 'Read(NEW)' '"live"'; do check "merged settings has $m" has "$d/.claude/settings.json" "$m"; done
check "live command wins" has "$d/.claude/commands/deploy.md" LIVE-CMD
check "conflict reported" has "$W/last.log" "conflict: kept"
check "re-enabled entries shown" has "$W/last.log" "OLD-ALLOW"
check "name clash reported" has "$W/last.log" "agents/dev.md has the same agent name"

echo "== checkouts and layouts"
d=$(newrepo crlf); install "$d"; sed -i '' $'s/$/\r/' "$d/docs-meta/runbook.md"; kitcmd "$d" status; check "CRLF is not an edit" has "$W/last.log" "0 changed"
d=$(newrepo shared); mkdir "$W/shared-claude"; ln -s "$W/shared-claude" "$d/.claude"; unchanged "$d" install "$d"; check "shared folder untouched" test -z "$(ls -A "$W/shared-claude")"
d=$(newrepo hooksfile); mkdir "$d/.claude"; echo x > "$d/.claude/hooks"; unchanged "$d" install "$d"
d=$(newrepo sub); install "$d"; mkdir "$d/module"; unchanged "$d" install "$d/module"

echo "== helper scripts"
H="$W/h"; mkdir -p "$H/sub"; (cd "$H" && git init -q && git commit -q --allow-empty -m i 2>/dev/null || g commit -q --allow-empty -m i)
cat > "$H/gradlew" <<'FAKE'
#!/bin/bash
echo "$*" >> starts
echo BUILD SUCCESSFUL
FAKE
cp "$H/gradlew" "$H/sub/"; chmod +x "$H/gradlew" "$H/sub/gradlew"
gw() { (cd "$H" && /bin/bash "$SRC/claude-hooks/fx-gradle.sh" "$@"); }
for t in test :app:testDebugUnitTest :s:iosSimulatorArm64Test jvmTest wasmJsBrowserTest integrationTest :s:compileKotlinJvm projects; do check "allows $t" gw $t; done
check "allows --tests" gw test --tests a.B
for t in publish uninstallDebugAndroidTest connectedAndroidTest installDebugAndroidTest; do nocheck "refuses $t" gw "$t"; done
nocheck "refuses option as --tests value" gw test --tests --init-script=/tmp/x
nocheck "refuses -p as --tests value" gw test --tests -p/tmp
nocheck "refuses -C subdirectory" gw -C sub test
mkdir -p "$W/nogit/x"; cp "$H/gradlew" "$W/nogit/x/"; nocheck "refuses -C outside git" bash -c "cd '$W/nogit' && /bin/bash '$SRC/claude-hooks/fx-gradle.sh' -C x test"
printf 'import sys\nsys.exit(0)\n' > "$H/json.py"
nocheck "guard ignores planted json.py" bash -c "cd '$H' && echo '{\"cwd\":\"$H\",\"tool_input\":{\"file_path\":\"App.kt\"}}' | CLAUDE_PROJECT_DIR='$H' /bin/bash '$SRC/claude-hooks/fx-write-guard.sh' architect-plan.md"
for a in architect tester; do check "$a hook fails closed" has "$SRC/claude-agents/$a.md" '|| exit 2'; done

echo "== second review"
# exact names need real Gradle (tests/gradle-test.sh); here: one start, check attached
rm -f "$H/starts"; check "four tasks run" gw test jvmTest :app:testDebugUnitTest integrationTest
check "one Gradle start" test "$(grep -c . "$H/starts")" = 1
check "name check attached" has "$H/starts" "exact-names.gradle"
nocheck "refuses bare compile" gw compile
prepare 4.0.0 revert 0; d="$W/r/revert"; echo MY-EDIT >> "$d/.claude/commands/fx-task.md"
check "4.0.0 committed" bash -c "cd '$d' && git add -A . ':(exclude)_claude_backup' && git -c user.name=t -c user.email=t@t commit -qm four"
install "$d"; (cd "$d" && git checkout -q .); install "$d"
check "reverted repo is migrated again" has "$d/CLAUDE.md" FENIX:BEGIN
kitcmd "$d" status; check "reverted repo complete" has "$W/last.log" "0 changed, 0 missing"
d=$(newrepo over); printf 'OVER-NOTE\n' > "$d/CLAUDE.md"; mkdir -p "$d/.claude/commands"; echo OVER-CMD > "$d/.claude/commands/deploy.md"; install "$d"
mv "$d/_claude_backup" "$W/first-backup"; old 4.0.0 "$d"; install "$d"
check "4.0.0 over 5.0.0: command live" has "$d/.claude/commands/deploy.md" OVER-CMD
check "4.0.0 over 5.0.0: note live" has "$d/CLAUDE.md" OVER-NOTE
d=$(newrepo overint); printf 'OVER-NOTE\n' > "$d/CLAUDE.md"; mkdir -p "$d/.claude/commands"; echo OVER-CMD > "$d/.claude/commands/deploy.md"; install "$d"
mv "$d/_claude_backup" "$W/first-backup2"
chmod 000 "$W/old/p3-fenix-4.0.0/claude-commands/fx-info.md"
(cd "$d" && /bin/bash "$W/old/p3-fenix-4.0.0/scripts/setup.sh" >"$W/old.log" 2>&1) && bad "4.0.0 should have failed midway"
chmod 644 "$W/old/p3-fenix-4.0.0/claude-commands/fx-info.md"; install "$d"
check "interrupted 4.0.0 over 5.0.0: command live" has "$d/.claude/commands/deploy.md" OVER-CMD
check "interrupted 4.0.0 over 5.0.0: note live" has "$d/CLAUDE.md" OVER-NOTE
d=$(newrepo noblock); install "$d"; printf 'ONLY-MINE\n' > "$d/CLAUDE.md"; install "$d"
check "missing block is added back" has "$d/CLAUDE.md" FENIX:BEGIN; check "own text stays" has "$d/CLAUDE.md" ONLY-MINE
d=$(newrepo parent); mkdir "$d/module"; (cd "$d/module" && /bin/bash "$W/old/p3-fenix-4.0.0/scripts/setup.sh" >"$W/old.log" 2>&1); install "$d"
check "module's own install still migrates" install "$d/module"
d=$(newrepo linkempty); printf '# linkempty\n' > "$d/AGENTS.md"; ln -s AGENTS.md "$d/CLAUDE.md"; install "$d"; kitcmd "$d" uninstall --apply
check "link kept when nothing else in it" test -L "$d/CLAUDE.md"; nocheck "no block left behind" has "$d/AGENTS.md" FENIX:
d=$(newrepo placeholder); install "$d"; sed -i '' '/^<!-- Filled in by/ s/$/ TYPED-AFTER/' "$d/CLAUDE.md"; kitcmd "$d" uninstall --apply
check "text after placeholder kept" has "$d/CLAUDE.md" TYPED-AFTER
d=$(newrepo rlink); mkdir -p "$d/.claude" "$W/shared-rules"; ln -s "$W/shared-rules" "$d/.claude/rules"; unchanged "$d" install "$d"
d=$(newrepo rfile); mkdir "$d/.claude"; echo x > "$d/.claude/rules"; unchanged "$d" install "$d"
d=$(newrepo dirkit); mkdir -p "$d/docs-meta/runbook.md"; unchanged "$d" install "$d"
d=$(newrepo broken); install "$d"; ln -s /nowhere "$d/.claude/rules/gone.md"; check "broken rule link doesn't block uninstall" kitcmd "$d" uninstall --apply
d=$(newrepo crhook); install "$d"; sed -i '' $'s/$/\r/' "$d/.claude/hooks/fx-gradle.sh"; install "$d"
nocheck "CRLF hook repaired" grep -q $'\r' "$d/.claude/hooks/fx-gradle.sh"
d=$(newrepo tl); install "$d"; rm -rf "$d/tasks"; mkdir -p "$W/ext-tasks"; echo T > "$W/ext-tasks/t"; ln -s "$W/ext-tasks" "$d/tasks"
check "uninstall with linked tasks" kitcmd "$d" uninstall --apply --remove tasks --remove nonsense
check "unknown name reported" has "$W/last.log" "Unknown --remove name"; check "link target untouched" test -f "$W/ext-tasks/t"
d=$(newrepo again); install "$d"; (cd "$d" && FENIX_FAIL_AFTER=10 python3 -I .claude/hooks/fx-kit.py uninstall --apply >/dev/null 2>&1)
check "interrupted uninstall can be re-run" kitcmd "$d" uninstall --apply

echo "== developer's answer reaches the plan and the tester"
F="$SRC/claude-commands/fx-task.md"
check "answer goes into Decisions before re-dispatch" has "$F" "Record the answer first"
check "re-architect offered in fix loop" has "$F" "Re-architect first"
check "re-architect offered at disposition" has "$F" "Re-architect — the plan itself was wrong"
check "tester judges against Decisions" has "$SRC/claude-agents/tester.md" '`Decisions` override `Items`'
check "architect keeps Decisions" has "$SRC/claude-agents/architect.md" 'Keep its `Decisions`'

echo "== resume knows whether the last worker finished"
D="$W/disp/tasks/t1"; mkdir -p "$D"; dp() { /bin/bash "$SRC/claude-hooks/fx-dispatch.sh" "$D"; }
check "first dispatch is clean" test "$(dp)" = clean
check "no log: recover" test "$(dp)" = recover
sleep 1; echo log > "$D/worker-log.md"
check "log newer than dispatch: clean" test "$(dp)" = clean
sleep 1
check "log older than last dispatch: recover" test "$(dp)" = recover
nocheck "missing task folder fails" /bin/bash "$SRC/claude-hooks/fx-dispatch.sh" "$W/disp/none"
check "fx-task runs the dispatch mark" has "$SRC/claude-commands/fx-task.md" "fx-dispatch.sh tasks/<task_id>"
check "worker reads the diff on recover" has "$SRC/claude-agents/worker.md" "With \`recover: yes\`"
check "blocked resume asks first" has "$SRC/claude-commands/fx-task.md" "ask the developer for the answer first"
d=$(newrepo dispinst); install "$d"; check "dispatch script installed" test -x "$d/.claude/hooks/fx-dispatch.sh"

echo "== phase changes stay in the frontmatter"
D="$W/phase"; mkdir -p "$D"; ph() { /bin/bash "$SRC/claude-hooks/fx-phase.sh" "$@"; }
printf -- '---\nstatus: open\nphase: worker\n---\n\nnote: phase: worker\nphase: worker\n' > "$D/task.md"
check "sets phase" ph "$D" tester in-progress
check "frontmatter phase" test "$(sed -n 3p "$D/task.md")" = "phase: tester"
check "frontmatter status" test "$(sed -n 2p "$D/task.md")" = "status: in-progress"
check "body untouched" test "$(grep -c 'phase: worker' "$D/task.md")" = 2
check "status optional" ph "$D" disposition
check "status kept" has "$D/task.md" "status: in-progress"
nocheck "unknown phase" ph "$D" testing
printf 'phase: worker\n' > "$D/task.md"; nocheck "no frontmatter" ph "$D" tester
check "left alone" test "$(cat "$D/task.md")" = "phase: worker"
check "fx-task uses it" has "$SRC/claude-commands/fx-task.md" "fx-phase.sh tasks/<task_id>"
d=$(newrepo phaseinst); install "$d"; check "phase script installed" test -x "$d/.claude/hooks/fx-phase.sh"

echo "== baseline recorded once"
d=$(newrepo base); install "$d"; (cd "$d" && g add -A && g commit -qm kit); mkdir -p "$d/tasks/t1"
printf -- '---\nbase:\nphase: approval\n---\nbase: note\n' > "$d/tasks/t1/task.md"; echo new > "$d/loose.txt"
bl() { (cd "$d" && /bin/bash .claude/hooks/fx-baseline.sh tasks/t1); }
check "records" test "$(bl)" = "$(git -C "$d" rev-parse HEAD)"
check "written to frontmatter" test "$(sed -n 2p "$d/tasks/t1/task.md")" = "base: $(git -C "$d" rev-parse HEAD)"
check "body untouched" has "$d/tasks/t1/task.md" "base: note"
check "untracked listed" has "$d/tasks/t1/base-untracked.txt" loose.txt
first="$(bl)"; echo more >> "$d/App.kt"
check "keeps the first base" test "$(bl)" = "$first"
printf -- '---\nbase: <commit>\n---\n' > "$d/tasks/t1/task.md"
check "dirty tree gets a stash commit" test "$(bl)" != "$first"
check "work stays" has "$d/App.kt" more
check "fx-task uses it" has "$SRC/claude-commands/fx-task.md" "fx-baseline.sh tasks/<task_id>"

check "architect keeps empty sections" has "$SRC/claude-agents/architect.md" 'write `- none` in an empty one'

for a in architect worker tester; do check "$a types the wrapper path relative" has "$SRC/claude-agents/$a.md" 'no absolute path'; done

echo "== re-architect and item ids"
check "architect keeps unchanged ids" has "$SRC/claude-agents/architect.md" 'an unchanged item keeps its id'
check "architect copies unchanged rows" has "$SRC/claude-agents/architect.md" 'copied word for word'
check "architect never reuses ids" has "$SRC/claude-agents/architect.md" 'Never reuse an id'
check "architect knows code may exist" has "$SRC/claude-agents/architect.md" 'may already be in the code'
check "plan records the highest id" has "$SRC/templates/architect-plan.md" 'Highest id used'
check "log records the plan row" has "$SRC/templates/worker-log.md" 'Plan row'
check "worker skips only unchanged done items" has "$SRC/claude-agents/worker.md" 'AND its row is unchanged'
nocheck "fx-task still skips by id alone" grep -qE 'keeps done items' "$SRC/claude-commands/fx-task.md"

echo "== KMP checks allowed, rewriting and publishing refused"
for t in detektMain detektMetadataCommonMain :app:detektAndroidDebug :inc:core:detektJvmMain linkDebugFrameworkIosArm64 :shared:linkReleaseFrameworkIosSimulatorArm64 detekt :app:lintDebug lint lintRelease ktlintCheck verifySqlDelightMigration :db:verifyCommonMainDatabaseMigration; do check "allows $t" gw "$t"; done
for t in detektBaselineMain detektGenerateConfig detektFormat detektMainBaseline lintFix lintFixDebug updateLintBaseline updateLintBaselineDebug detektBaseline ktlintFormat lintFormat lintPublish linkDebugExecutableMacosArm64 verifyPaparazziDebug publishFrameworkToMaven installDist connectedDebugAndroidTest deviceCheck; do nocheck "refuses $t" gw "$t"; done

echo "== rules loading text"
for f in runbook.md templates/rules-module.md "P-3 (Fenix)- READ BEFORE FIRST.md"; do nocheck "$f still says read only" grep -qE 'matching READ|is READ|not on write' "$SRC/$f"; done

# --- zip --------------------------------------------------------------------
echo "== install from the zip"
check "zip list matches its files" bash -c "mkdir '$W/v' && cd '$W/v' && unzip -q '$W/src/dist/p3-fenix-$VER.zip' && cd p3-fenix-$VER && python3 -I claude-hooks/fx-kit.py list --kit . --version $VER | cmp - fenix-files.txt"
d=$(newrepo zip); unzip -q "$W/src/dist/p3-fenix-$VER.zip" -d "$W/z"
check "zip install" bash -c "cd '$d' && /bin/bash '$W/z/p3-fenix-$VER/scripts/setup.sh'"
check "no dev files in zip" bash -c "! unzip -l '$W/src/dist/p3-fenix-$VER.zip' | grep -E 'prompt|/tests/|/build/|\.git/'"

echo; echo "passed: $PASS  failed: $FAIL"
(( FAIL == 0 ))

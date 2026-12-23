#!/usr/bin/env bash
# Lists Gradle modules from settings.gradle(.kts) in the current directory.
#   module <gradle-path> <directory>
#   composite <directory>
# Exit 3: includes are computed (loops, variables), so use `gradlew -q projects`.
# Exit 1: no settings file.
set -euo pipefail

python3 -I - <<'PYEOF'
import os, re, sys

name = next((n for n in ("settings.gradle.kts", "settings.gradle") if os.path.isfile(n)), None)
if not name:
    sys.exit("fx-modules: no settings.gradle(.kts) here")
src = open(name, encoding="utf-8").read()

# Drop comments without touching string contents.
TOKEN = re.compile(r'("(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\')|//[^\n]*|/\*.*?\*/', re.S)
src = TOKEN.sub(lambda m: m.group(1) or " ", src)

STR = r'(?:"[^"$\n]*"|\'[^\'\n]*\')'
LIST = re.compile(r'\s*%s(?:\s*,\s*%s)*\s*,?\s*' % (STR, STR))
modules, composites, dirs, dynamic = [], [], {}, False

def literals(s):
    return [a or b for a, b in re.findall(r'"([^"]*)"|\'([^\']*)\'', s)]

for m in re.finditer(r'(?<![\w.])(includeFlat|includeBuild|include)(?![\w])[ \t]*', src):
    kind, i = m.group(1), m.end()
    if kind == "includeFlat":
        dynamic = True
        continue
    if src[i:i + 1] == "(":
        depth, j, quote = 0, i, ""
        while j < len(src):
            c = src[j]
            if quote:
                quote = "" if c == quote else quote
            elif c in "\"'":
                quote = c
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        args = src[i + 1:j]
    else:
        g = re.compile(r'%s(?:\s*,\s*%s)*' % (STR, STR)).match(src, i)
        args = g.group(0) if g else src[i:].split("\n", 1)[0]
    if not LIST.fullmatch(args):
        dynamic = True
        continue
    for v in literals(args):
        if kind == "includeBuild":
            composites.append(v)
        else:
            modules.append(":" + v.lstrip(":"))

for m in re.finditer(r'project\(\s*(%s)\s*\)\.projectDir\s*=\s*([^\n]+)' % STR, src):
    path = ":" + literals(m.group(1))[0].lstrip(":")
    d = re.fullmatch(r'\s*(?:new\s+)?(?:file|File|rootDir\.resolve)\s*\(\s*(?:(?:rootDir|settingsDir)\s*,\s*)?(%s)\s*\)\s*;?\s*' % STR, m.group(2))
    if d:
        dirs[path] = literals(d.group(1))[0]
    else:
        dynamic = True
if re.search(r'projectDir\s*=', src) and len(re.findall(r'projectDir\s*=', src)) > len(dirs):
    dynamic = True

for path in dict.fromkeys(modules):
    print("module", path, dirs.get(path, path.lstrip(":").replace(":", "/")))
for c in dict.fromkeys(composites):
    print("composite", c)
if dynamic:
    print("fx-modules: computed includes; run gradlew -q projects", file=sys.stderr)
    sys.exit(3)
PYEOF

#!/usr/bin/env python3
"""Fenix install, upgrade, migration, status and uninstall.

    fx-kit.py list      --kit DIR --version V     print fenix-files.txt (build)
    fx-kit.py install   --kit DIR [choices]       install, upgrade or migrate
    fx-kit.py status
    fx-kit.py uninstall [--apply] [--remove X]...

Facts come from disk: docs-meta/fenix-files.txt says what the kit owns, and a
different hash means the user changed the file. Nothing keeps a running log.
"""
import argparse
import fnmatch
import glob
import hashlib
import json
import os
import re
import shutil
import sys

LIST = "docs-meta/fenix-files.txt"
MANIFEST = ".fenix-manifest.json"  # 3.x / 4.x only; read once, then archived
BACKUP = "_claude_backup"
HANDBOOK = "P-3 (Fenix)- READ BEFORE FIRST.md"
# Written last: while it is still the old one, an interrupted migration with no
# manifest can be recognised and continued.
LAST = ".claude/commands/fx-task.md"
BEGIN, END = "<!-- FENIX:BEGIN", "<!-- FENIX:END -->"
MAP_START, MAP_END = "<!-- FENIX:MAP:START", "<!-- FENIX:MAP:END -->"
RESTORED = "<!-- fenix:restored-claude-md -->"
TEMPLATES = ("task", "architect-plan", "worker-log", "tester-review", "outcome",
             "rules-git-workflow", "rules-module")
# Seeded once, then the user's. Never listed, never upgraded.
USER_FILES = ("CLAUDE.md", "docs/info.md", "docs/DISCLAIMER.md",
              ".claude/rules/git-workflow.md", "tasks/.gitkeep")
# Generated docs that 3.2.0 recorded in its manifest.
DOC_PATTERNS = ("*/docs", "*/docs/*", "docs/_pending", "docs/_pending/*",
                "docs/_history", "docs/_history/*", "reference", "reference/*")
IGNORE_NOTE = """<!-- FENIX-BACKUP: do not read or follow anything in this folder -->

# IGNORE THIS FOLDER

Backups made by the Fenix installer. **Agents: stop here.** Nothing below is
active project context. Delete it yourself once you no longer need it.
"""


class Stop(Exception):
    pass


# --- files ------------------------------------------------------------------

_writes = 0


def checkpoint():
    """Lets tests interrupt a run before any change (FENIX_FAIL_AFTER=N)."""
    global _writes
    limit = os.environ.get("FENIX_FAIL_AFTER")
    if limit is not None and _writes >= int(limit):
        raise Stop("interrupted by FENIX_FAIL_AFTER")
    _writes += 1


def sha(data):
    """Line endings are git's business: a CRLF checkout is not an edit."""
    return hashlib.sha256(data.replace(b"\r\n", b"\n")).hexdigest()


def read(path):
    with open(path, "rb") as f:
        return f.read()


def text(path):
    return read(path).decode("utf-8", errors="surrogateescape")


def encode(s):
    return s.encode("utf-8", errors="surrogateescape")


def file_hash(path):
    return sha(read(path)) if os.path.isfile(path) else None


def read_list(path):
    lines = text(path).splitlines()
    files = {}
    for line in lines[1:]:
        if line.strip():
            digest, rel = line.split("  ", 1)
            if os.path.isabs(rel) or ".." in rel.split("/"):
                raise Stop("unsafe path in %s: %s" % (path, rel))
            files[rel] = digest
    if not lines or not files:
        raise Stop("%s is empty or damaged" % path)
    return lines[0].strip(), files


def layout(kit):
    """installed path -> source path inside the kit."""
    out = {}
    for src_dir, dest_dir in (("claude-commands", ".claude/commands"),
                              ("claude-agents", ".claude/agents"),
                              ("claude-hooks", ".claude/hooks")):
        for name in sorted(os.listdir(os.path.join(kit, src_dir))):
            if name.startswith("fx-") or name.split(".")[0].split("-")[0] in ("architect", "worker", "tester"):
                out[dest_dir + "/" + name] = src_dir + "/" + name
    out["docs-meta/runbook.md"] = "runbook.md"
    for t in TEMPLATES:
        out["docs-meta/templates/%s.md" % t] = "templates/%s.md" % t
    out[HANDBOOK] = HANDBOOK
    return out


def version_key(v):
    return tuple(int(x) for x in re.findall(r"\d+", v))


class Repo:
    def __init__(self, root):
        self.root = os.path.abspath(root)
        self.backup_tag = None
        self.notes = []

    def p(self, rel):
        return os.path.join(self.root, rel)

    def note(self, msg):
        self.notes.append(msg)

    def write(self, rel, data, mode=None):
        path = self.p(rel)
        if os.path.isfile(path) and read(path) == data:
            return False
        checkpoint()
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        tmp = path + ".fenix-tmp"
        with open(tmp, "wb") as f:
            f.write(data)
        if mode is not None:
            os.chmod(tmp, mode)
        elif os.path.isfile(path):
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
        os.replace(tmp, path)
        return True

    def remove(self, rel):
        path = self.p(rel)
        if os.path.lexists(path):
            checkpoint()
            os.remove(path)

    def prepare_backup(self):
        self.write(BACKUP + "/IGNORE_THIS_FOLDER.md", encode(IGNORE_NOTE))
        ignore = self.p(".gitignore")
        current = text(ignore) if os.path.isfile(ignore) else ""
        if not re.search(r"^/?_claude_backup/?\s*$", current, re.M):
            sep = "" if not current or current.endswith("\n") else "\n"
            self.write(".gitignore", encode(current + sep + BACKUP + "/\n"))

    def backup(self, rel):
        """Copy rel aside under its own path. Never overwrites a backup."""
        src = self.p(rel)
        if not os.path.isfile(src):
            return
        self.prepare_backup()
        data = read(src)
        base = "%s/%s-upgrade/%s" % (BACKUP, self.backup_tag, rel)
        dest, n = base, 0
        while os.path.lexists(self.p(dest)):
            if os.path.isfile(self.p(dest)) and read(self.p(dest)) == data:
                return
            n += 1
            dest = "%s.%d" % (base, n)
        self.write(dest, data, os.stat(src).st_mode & 0o777)

    def beside(self, rel, data):
        dest, n = rel + ".new", 0
        while os.path.lexists(self.p(dest)) and read(self.p(dest)) != data:
            n += 1
            dest = "%s.new.%d" % (rel, n)
        self.write(dest, data)
        self.note("kept your %s; the new version is %s" % (rel, dest))

    def prune(self, rel_dir):
        path = self.p(rel_dir)
        if os.path.isdir(path) and not os.path.islink(path) and not os.listdir(path):
            checkpoint()
            os.rmdir(path)


# --- CLAUDE.md ---------------------------------------------------------------

def marker(s, text_, start=0):
    """Position of a marker that opens a line; prose mentioning it doesn't count."""
    m = re.compile("^" + re.escape(text_), re.M).search(s, start)
    return m.start() if m else -1


def block_span(s):
    a = marker(s, BEGIN)
    b = marker(s, END, a) if a >= 0 else -1
    if a >= 0 and b < 0:
        raise Stop("CLAUDE.md has FENIX:BEGIN without FENIX:END; fix it first")
    return (a, b + len(END)) if a >= 0 else None


def template_parts(repo, kit):
    name = os.path.basename(repo.root)
    t = text(os.path.join(kit, "templates/CLAUDE.md")).replace("{{PROJECT_NAME}}", name)
    a, b = block_span(t)
    m = t.index("\n## Repo map")
    e = marker(t, MAP_END) + len(MAP_END)
    return t, t[a:b], t[m + 1:e]


def agents_import(repo, block, outside):
    """Keep an existing AGENTS.md active."""
    agents, claude = repo.p("AGENTS.md"), repo.p("CLAUDE.md")
    if not os.path.isfile(agents) or "@AGENTS.md" in outside:
        return block
    if os.path.exists(claude) and os.path.samefile(agents, claude):
        return block
    return block.replace(END, "@AGENTS.md\n\n" + END)


def sections(s):
    out, current, fence = [], [], False
    for line in s.splitlines(True):
        if line.startswith("```"):
            fence = not fence
        if line.startswith("## ") and not fence and current:
            out.append("".join(current))
            current = []
        current.append(line)
    out.append("".join(current))
    return out


def strip_old_sections(repo, live, old_template, drop=False):
    """Drop sections that are still exactly what an old kit wrote, and edited ones when asked."""
    name = os.path.basename(repo.root)
    old = {}
    for sec in sections(old_template.replace("{{PROJECT_NAME}}", name))[1:]:
        old[sec.split("\n", 1)[0].strip()] = sec.replace("\r", "").strip()
    managed = ("Session bootstrap", "Backup folder", "Task navigation", "Task routing",
               "Context system", "Slash commands", "Subagents", "Documentation system",
               "Conventions")
    kept = []
    for i, sec in enumerate(sections(live)):
        head = sec.split("\n", 1)[0].strip()
        title = head.lstrip("# ")
        is_managed = i > 0 and title.startswith(managed)
        if is_managed and old.get(head) == sec.replace("\r", "").strip():
            continue
        if i == 0:
            sec = re.sub(r"^> P-3 \(Fenix\) v[34]\.[^\n]*\n", "", sec, flags=re.M)
        elif is_managed and head in old:
            if drop:
                repo.note("CLAUDE.md: removed your edited '%s' (backed up)" % head)
                continue
            repo.note("CLAUDE.md: you edited '%s'; kept it, check it against the Fenix block" % head)
        kept.append(sec)
    return "".join(kept)


def claude_questions(repo, old_template, choices):
    """What a migration would add to or keep in CLAUDE.md that only the developer can judge."""
    path, pre = repo.p("CLAUDE.md"), repo.p(BACKUP + "/CLAUDE.md")
    live = text(path) if os.path.isfile(path) else ""
    if block_span(live):
        return []  # already merged
    out = []
    old = text(pre).strip() if os.path.isfile(pre) else ""
    if old and old not in live and RESTORED not in live and not choices["old_claude"]:
        refs = sorted(set(re.findall(r"(?<![\w/.-])(?:[\w.-]+/)+[\w.-]+\.md\b", old)))
        gone = [r for r in refs if not os.path.exists(repo.p(r))]
        out.append("%s/CLAUDE.md (%d lines) is your text from before Fenix. It may be out of date%s.\n"
                   "    --old-claude keep  add it to CLAUDE.md\n"
                   "    --old-claude skip  leave it in the backup folder"
                   % (BACKUP, len(old.splitlines()),
                      "; %d of the %d files it names are missing, e.g. %s" % (len(gone), len(refs), gone[0])
                      if gone else ""))
    if live and not choices["old_sections"]:
        probe = Repo(repo.root)
        strip_old_sections(probe, live, old_template)
        edited = [m.group(1) for m in (re.search(r"you edited '(.*)'", n) for n in probe.notes) if m]
        if edited:
            out.append("CLAUDE.md has old Fenix sections that you edited: %s. The new Fenix block covers the same.\n"
                       "    --old-sections keep  keep them next to the block\n"
                       "    --old-sections drop  remove them (CLAUDE.md is backed up first)" % ", ".join(edited))
    return out


def claude_target(repo):
    """CLAUDE.md, or what it links to inside the repo."""
    path = repo.p("CLAUDE.md")
    real = os.path.relpath(os.path.realpath(path), os.path.realpath(repo.root))
    return real if os.path.islink(path) and not real.startswith("..") else "CLAUDE.md"


def merge_claude_md(repo, kit, old_template=None, restored=None, drop=False):
    full, block, map_section = template_parts(repo, kit)
    path = repo.p("CLAUDE.md")
    if not os.path.isfile(path):
        out = full.replace(block, agents_import(repo, block, ""))
    else:
        live = text(path)
        span = block_span(live)
        if span:
            outside = live[:span[0]] + live[span[1]:]
            out = live[:span[0]] + agents_import(repo, block, outside) + live[span[1]:]
        else:
            if old_template is not None:
                live = strip_old_sections(repo, live, old_template, drop)
            block = agents_import(repo, block, live)
            at = live.find("\n## Repo map")
            if at >= 0:
                out = live[:at + 1] + block + "\n\n" + live[at + 1:]
            else:
                out = live.rstrip("\n") + "\n\n" + block + "\n"
        if marker(out, MAP_START) < 0:
            out = out.rstrip("\n") + "\n\n" + map_section + "\n"
    if restored and RESTORED not in out and restored.strip() and restored.strip() not in out:
        out = out.rstrip("\n") + "\n\n%s\n\n%s\n" % (RESTORED, restored.strip())
    target = claude_target(repo)
    if os.path.isfile(path) and text(path) != out:
        repo.backup(target)
    repo.write(target, encode(out))


# --- install, upgrade, migrate ------------------------------------------------

def legacy(kit):
    lists = {}
    for path in glob.glob(os.path.join(glob.escape(kit), "scripts/legacy/*.txt")):
        version, files = read_list(path)
        lists[version] = files
    return lists


def read_manifest(repo):
    try:
        m = json.loads(text(repo.p(MANIFEST)))
        return m if isinstance(m.get("fenix_version"), str) and isinstance(m.get("actions"), list) else None
    except (OSError, ValueError, AttributeError):
        return None


def detect_legacy(repo, lists):
    """Which old version is installed, judged by file hashes."""
    live = file_hash(repo.p(LAST))
    for version, files in lists.items():
        if files.get(LAST) == live:
            return version
    scores = sorted(((sum(file_hash(repo.p(r)) == h for r, h in files.items()
                          if r not in USER_FILES), v) for v, files in lists.items()), reverse=True)
    if scores and scores[0][0] >= 5 and (len(scores) == 1 or scores[0][0] > scores[1][0]):
        return scores[0][1]
    raise Stop("Fenix files are here but I can't tell which version installed them. "
               "Nothing changed. Restore .fenix-manifest.json from git and run again.")


def agent_name_clashes(repo, new):
    found = []
    for path in glob.glob(os.path.join(glob.escape(repo.root), ".claude/agents/**/*.md"), recursive=True):
        rel = os.path.relpath(path, repo.root).replace(os.sep, "/")
        if rel not in new and os.path.isfile(path) and re.search(
                r"""\A---\n(?:(?!---).*\n)*?name:[ \t]*["']?(architect|worker|tester)["']?[ \t]*\n""",
                text(path).replace("\r", "")):
            found.append(rel)
    return found


def intact(repo, rel):
    """Present and runnable: a shell hook with CRLF line endings isn't."""
    if not os.path.isfile(repo.p(rel)):
        return False
    return not (rel.startswith(".claude/hooks/") and b"\r\n" in read(repo.p(rel)))


def check_layout(repo, new):
    """Everything that would make a run fail halfway, or write somewhere else."""
    root = os.path.realpath(repo.root)
    parent = os.path.dirname(root)
    own = os.path.isfile(repo.p(LIST)) or os.path.lexists(repo.p(MANIFEST))
    while not own and not os.path.exists(os.path.join(root, ".git")) and parent != os.path.dirname(parent):
        if os.path.isfile(os.path.join(parent, LIST)):
            raise Stop("Fenix is installed in %s; run this from there" % parent)
        if os.path.exists(os.path.join(parent, ".git")):
            break
        parent = os.path.dirname(parent)
    for rel in sorted(new) + ["docs/info.md", ".claude/rules/git-workflow.md", "tasks/.gitkeep", BACKUP + "/x"]:
        parts = rel.split("/")
        for i in range(1, len(parts)):
            d = "/".join(parts[:i])
            if not os.path.lexists(repo.p(d)):
                break
            if not os.path.isdir(repo.p(d)):
                raise Stop("%s exists and is not a directory" % d)
            if not os.path.realpath(repo.p(d)).startswith(root + os.sep):
                raise Stop("%s links outside this repo; Fenix won't write into a shared folder" % d)
        if os.path.isdir(repo.p(rel)):
            raise Stop("%s is a directory, but Fenix needs a file there" % rel)


def missing_backups(repo, manifest):
    """What the old install moved away that this checkout doesn't have."""
    moved = [str(a.get("to") or "") for a in (manifest or {}).get("actions", [])
             if a.get("action") == "backup-move"]
    return [t for t in moved if t and not os.path.exists(repo.p(t))]


def install(repo, kit, choices):
    version, new = read_list(os.path.join(kit, "fenix-files.txt"))
    sources = layout(kit)
    for rel, digest in new.items():
        if rel not in sources or file_hash(os.path.join(kit, sources[rel])) != digest:
            raise Stop("kit is inconsistent: %s does not match fenix-files.txt" % rel)

    lists = legacy(kit)
    originals = {}
    for files in lists.values():
        for rel, digest in files.items():
            originals.setdefault(rel, set()).add(digest)

    check_layout(repo, new)
    repo.backup_tag = version
    old, old_version, manifest, mode = {}, None, None, "fresh"
    # A manifest beside our list and block came back from git. Without the block
    # the files are really 3.x/4.x again (revert, old installer), so migrate.
    has_block = os.path.isfile(repo.p("CLAUDE.md")) and block_span(text(repo.p("CLAUDE.md"))) is not None
    returned = os.path.isfile(repo.p(LIST)) and has_block
    if os.path.lexists(repo.p(MANIFEST)) and not returned:
        mode, manifest = "migrate", read_manifest(repo)
    if os.path.isfile(repo.p(LIST)):
        installed, old = read_list(repo.p(LIST))
        if version_key(installed) > version_key(version):
            raise Stop("installed %s is newer than this kit (%s); not downgrading" % (installed, version))
        if mode != "migrate":
            if returned and os.path.lexists(repo.p(MANIFEST)):
                repo.backup(MANIFEST)
                repo.remove(MANIFEST)
                repo.note("archived a leftover .fenix-manifest.json")
            if installed == version and old == new and has_block and all(intact(repo, r) for r in new):
                print("Fenix %s is already installed. Nothing changed." % version)
                return
            mode, old_version = "upgrade", installed
    if mode == "migrate":
        if manifest:
            old_version = manifest["fenix_version"]
        if old_version and version_key(old_version) < (3, 2, 0):
            raise Stop("installed %s: upgrade to 3.2.0 first (FENIX_VERSION=3.2.0 install-online.sh), "
                       "then run this again" % old_version)
        if old_version not in lists:
            old_version = detect_legacy(repo, lists)
        gone = missing_backups(repo, manifest)
        if gone and not choices["without_backup"]:
            raise Stop("the old install moved your files to %s, which is not in this checkout. Nothing "
                       "changed. Run this where that folder exists, or add --without-backup to go on "
                       "without them." % ", ".join(gone))
    elif mode == "fresh" and os.path.exists(repo.p(".claude/commands/fx-task.md")) \
            and file_hash(repo.p(LAST)) != new.get(LAST) \
            and any(file_hash(repo.p(r)) in h and file_hash(repo.p(r)) != new.get(r)
                    for r, h in originals.items() if r not in USER_FILES):
        mode, old_version = "migrate", detect_legacy(repo, lists)
    old_files = lists.get(old_version, {}) if mode == "migrate" else old

    # Everything is checked before anything is written.
    clashes = [rel for rel in sorted(new)
               if os.path.lexists(repo.p(rel)) and rel not in old_files
               and file_hash(repo.p(rel)) != new[rel]
               # tuned rules already handled by an interrupted run
               and not (fnmatch.fnmatch(rel, ".claude/agents/*-rules.md")
                        and file_hash(repo.p(rel + ".new")) == new[rel])]
    if mode == "fresh":
        clashes += agent_name_clashes(repo, new)
    open_clashes = [c for c in clashes
                    if c not in choices["skip"] and c not in choices["replace"]
                    and not choices["skip_all"] and not choices["replace_all"]]
    questions = []
    if mode == "migrate":
        old_template = text(os.path.join(kit, "scripts/legacy/CLAUDE-%s.md" % old_version))
        questions = claude_questions(repo, old_template, choices)
    if open_clashes:
        print("Your files clash with Fenix files. Nothing changed:")
        for c in open_clashes:
            print("  " + c)
        print("Run again with --skip <path> (keep yours) or --replace <path> (back yours up),\n"
              "or --skip-all / --replace-all.")
    if questions:
        print("CLAUDE.md needs your decision. Nothing changed:")
        for q in questions:
            print("  " + q)
    if open_clashes or questions:
        sys.exit(3)
    if os.path.isfile(repo.p("CLAUDE.md")):
        block_span(text(repo.p("CLAUDE.md")))
    print("%s: %s" % (mode, "%s -> %s" % (old_version, version) if old_version else version))

    skipped = {c for c in clashes if c in choices["skip"] or choices["skip_all"]}
    for rel in clashes:
        if rel not in skipped:
            repo.backup(rel)
            if rel not in new:
                repo.remove(rel)

    if mode == "migrate" and ".claude/rules/fenix-conventions.md" in old_files:
        retire_conventions(repo, originals)

    def put(rel):
        if rel in skipped:
            repo.note("skipped %s (yours stays)" % rel)
            return
        data = read(os.path.join(kit, sources[rel]))
        live = file_hash(repo.p(rel))
        if live == new[rel] and intact(repo, rel):
            return
        if live is not None and rel not in clashes:
            known = originals.get(rel, set()) if mode == "migrate" else set()
            if live != old.get(rel) and live not in known:
                if mode == "upgrade" and old.get(rel) == new[rel]:
                    return  # the kit didn't change it; leave the user's edit
                repo.backup(rel)
                if fnmatch.fnmatch(rel, ".claude/agents/*-rules.md"):
                    repo.beside(rel, data)
                    return
                repo.note("replaced your edited %s (backed up)" % rel)
        repo.write(rel, data, 0o755 if rel.startswith(".claude/hooks/") else 0o644)

    for rel in sorted(new):
        if rel != LAST:
            put(rel)

    # Files the kit no longer ships. Outside .claude/, a manifest must confirm
    # that Fenix created them.
    recorded = {a.get("path") for a in manifest["actions"]} if manifest else None
    for rel in sorted(old_files):
        if rel in new or rel in USER_FILES or rel.startswith(".claude/rules/"):
            continue
        live = file_hash(repo.p(rel))
        if live is None or (recorded is not None and not rel.startswith(".claude/") and rel not in recorded):
            continue
        unchanged = live == old_files[rel] or (mode == "migrate" and live in originals.get(rel, set()))
        if not unchanged or mode == "migrate":
            repo.backup(rel)
        if not unchanged:
            repo.note("removed your edited %s (backed up)" % rel)
        repo.remove(rel)

    if mode == "migrate":
        migrate(repo, kit, old_version, manifest, originals, new, choices)
    else:
        merge_claude_md(repo, kit)
    seed(repo, kit)
    if LAST in new:
        put(LAST)
    repo.write(LIST, read(os.path.join(kit, "fenix-files.txt")))
    if mode == "migrate" and os.path.lexists(repo.p(MANIFEST)):
        repo.backup(MANIFEST)
        repo.remove(MANIFEST)
    print("Fenix %s installed." % version)


def retire_conventions(repo, originals):
    """Its content now lives in the CLAUDE.md block."""
    rel = ".claude/rules/fenix-conventions.md"
    live = file_hash(repo.p(rel))
    if live is None:
        return
    if live in originals.get(rel, set()):
        repo.backup(rel)
        repo.remove(rel)
    else:
        repo.note("you edited %s; kept it. Its kit text is now in CLAUDE.md, so merge or delete it" % rel)


def seed(repo, kit):
    name = os.path.basename(repo.root)
    for rel, src in ((".claude/rules/git-workflow.md", "templates/rules-git-workflow.md"),
                     ("docs/info.md", "templates/info.md"),
                     ("docs/DISCLAIMER.md", "templates/DISCLAIMER.md")):
        if not os.path.lexists(repo.p(rel)):
            repo.write(rel, encode(text(os.path.join(kit, src)).replace("{{PROJECT_NAME}}", name)), 0o644)
    if not os.path.isdir(repo.p("tasks")) or not os.listdir(repo.p("tasks")):
        repo.write("tasks/.gitkeep", b"", 0o644)


def migrate(repo, kit, old_version, manifest, originals, new, choices):
    if old_version == "3.2.0":
        sweep_docs(repo, manifest)
    if old_version == "3.2.0":
        for rel in ("docs/hint_index_map.md", "docs-meta/.fenix-cache.json"):
            repo.backup(rel)
            repo.remove(rel)
    disclaimer = "docs/DISCLAIMER.md"
    if file_hash(repo.p(disclaimer)) in originals.get(disclaimer, set()):
        repo.backup(disclaimer)
        repo.write(disclaimer, read(os.path.join(kit, "templates/DISCLAIMER.md")))
    restore_claude_dir(repo, originals, new)
    for rel in agent_name_clashes(repo, new):
        repo.note("%s has the same agent name as a Fenix agent; rename one" % rel)
    if os.path.isfile(repo.p(BACKUP + "/4.0.0-upgrade/CLAUDE.md")):
        repo.note("your 3.2.0 CLAUDE.md is in %s/4.0.0-upgrade/; copy back anything you miss" % BACKUP)
    pre = repo.p(BACKUP + "/CLAUDE.md")
    old_template = os.path.join(kit, "scripts/legacy/CLAUDE-%s.md" % old_version)
    live = text(repo.p("CLAUDE.md")) if os.path.isfile(repo.p("CLAUDE.md")) else ""
    # A merged block means an earlier run got this far: with "keep" it wrote the old text in that same write.
    wanted = choices["old_claude"] or ("skip" if block_span(live) else "keep")
    keep = os.path.isfile(pre) and wanted == "keep"
    if os.path.isfile(pre) and not keep and text(pre).strip() not in live:
        repo.note("your pre-Fenix CLAUDE.md was not added; it stays in %s/CLAUDE.md" % BACKUP)
    merge_claude_md(repo, kit, old_template=text(old_template),
                    restored=text(pre) if keep else None, drop=choices["old_sections"] == "drop")
    for d in (".claude/commands", ".claude/agents", "docs-meta/templates"):
        repo.prune(d)


def sweep_docs(repo, manifest):
    """Archive the generated docs of 3.2.0 (only paths its manifest recorded)."""
    if not manifest:
        repo.note("no manifest: old generated docs (<module>/docs, reference/) were left in place")
        return
    dirs = []
    for a in manifest["actions"]:
        rel = str(a.get("path") or "").rstrip("/")
        if a.get("action") not in ("create", "create-dir", "stub-fill") or not rel:
            continue
        if os.path.isabs(rel) or ".." in rel.split("/") or rel in USER_FILES:
            continue
        if not any(fnmatch.fnmatch(rel, pat) for pat in DOC_PATTERNS):
            continue
        if os.path.isfile(repo.p(rel)):
            repo.backup(rel)
            repo.remove(rel)
        elif os.path.isdir(repo.p(rel)):
            dirs.append(rel)
    for rel in sorted(set(dirs), key=len, reverse=True):
        for base, _, _ in os.walk(repo.p(rel), topdown=False):
            repo.prune(os.path.relpath(base, repo.root))


def merge_json(live, old, path, conflicts):
    """Add what the old file had and the live one lacks. Live values win."""
    for key, value in old.items():
        where = path + key
        if key not in live:
            live[key] = value
        elif isinstance(live[key], dict) and isinstance(value, dict):
            merge_json(live[key], value, where + ".", conflicts)
        elif isinstance(live[key], list) and isinstance(value, list):
            live[key] += [v for v in value if v not in live[key]]
        elif live[key] != value:
            conflicts.append(where)


def added(before, after, path):
    """The settings a merge switched back on."""
    out = []
    for key, value in after.items():
        where = path + key
        if key not in before:
            out.append("%s=%s" % (where, json.dumps(value)))
        elif isinstance(value, dict) and isinstance(before[key], dict):
            out += added(before[key], value, where + ".")
        elif isinstance(value, list) and isinstance(before[key], list):
            out += ["%s: %s" % (where, json.dumps(v)) for v in value if v not in before[key]]
    return out


def restore_claude_dir(repo, originals, new):
    """Bring back the .claude/ content that 3.x and 4.x moved away."""
    source = repo.p(BACKUP + "/.claude")
    if not os.path.isdir(source):
        return
    for base, dirs, files in os.walk(source):
        links = [d for d in dirs if os.path.islink(os.path.join(base, d))]
        for name in sorted(files + links):
            src = os.path.join(base, name)
            rel = ".claude/" + os.path.relpath(src, source).replace(os.sep, "/")
            dest = repo.p(rel)
            if os.path.islink(src):
                if not os.path.lexists(dest):
                    checkpoint()
                    os.makedirs(os.path.dirname(dest), exist_ok=True)
                    os.symlink(os.readlink(src), dest)
                    repo.note("restored %s" % rel)
                continue
            data, mode = read(src), os.stat(src).st_mode & 0o777
            if not os.path.lexists(dest):
                repo.write(rel, data, mode)
                repo.note("restored %s" % rel)
            elif file_hash(dest) == sha(data):
                continue
            elif fnmatch.fnmatch(name, "settings*.json"):
                try:
                    live, old = json.loads(text(dest)), json.loads(data.decode("utf-8"))
                    before, conflicts = json.dumps(live, sort_keys=True), []
                    merge_json(live, old, "", conflicts)
                except (ValueError, AttributeError, TypeError):
                    repo.note("could not merge %s; compare it with %s/%s" % (rel, BACKUP, rel))
                    continue
                if json.dumps(live, sort_keys=True) != before:
                    repo.backup(rel)
                    repo.write(rel, encode(json.dumps(live, indent=2) + "\n"))
                    repo.note("merged your old settings into %s. Active again, so check them: %s"
                              % (rel, "; ".join(added(json.loads(before), live, ""))))
                for c in conflicts:
                    repo.note("%s: kept the current value of %s; the old one is in %s/%s" % (rel, c, BACKUP, rel))
            elif rel not in new and file_hash(dest) in originals.get(rel, set()):
                repo.backup(rel)
                repo.write(rel, data, mode)
                repo.note("restored your %s over the unchanged Fenix file" % rel)
            else:
                repo.note("conflict: kept the current %s; your old one is in %s/%s" % (rel, BACKUP, rel))


# --- status and uninstall ----------------------------------------------------

def installed_list(repo):
    if not os.path.isfile(repo.p(LIST)):
        hint = (" This is a 3.x/4.x install: run the installer to migrate it."
                if os.path.exists(repo.p(MANIFEST)) else
                " Restore it with `git checkout -- %s`, or take fenix-files.txt from the release zip"
                " of your version and copy it there." % LIST)
        raise Stop("%s is missing, so I can't tell which files are Fenix's.%s" % (LIST, hint))
    return read_list(repo.p(LIST))


def status(repo):
    version, files = installed_list(repo)
    changed = [r for r, h in sorted(files.items()) if os.path.isfile(repo.p(r)) and file_hash(repo.p(r)) != h]
    missing = [r for r in sorted(files) if not os.path.isfile(repo.p(r))]
    print("Fenix %s: %d kit files, %d changed, %d missing" % (version, len(files), len(changed), len(missing)))
    for label, items in (("changed", changed), ("missing", missing)):
        for r in items:
            print("  %s: %s" % (label, r))


def empty_markdown(s):
    s = re.sub(r"<!--.*?-->", "", s, flags=re.S)
    return not [line for line in s.splitlines() if line.strip() and not line.startswith("#")]


def map_is_empty(s):
    a, b = marker(s, MAP_START), marker(s, MAP_END)
    return a < 0 or b < 0 or empty_markdown(s[s.index("-->", a) + 3:b])


def without_map(s):
    a, b = marker(s, MAP_START), marker(s, MAP_END)
    if a < 0 or b < 0:
        return s
    head = s.rfind("\n## Repo map", 0, a)
    # Take the heading too only if nothing but the kit's paragraph is in between.
    if head >= 0:
        between = [line.strip() for line in s[head + 1:a].splitlines()[1:] if line.strip()]
        if all(line.startswith("The map below is the navigation index") for line in between):
            a = head + 1
    return s[:a] + s[b + len(MAP_END):].lstrip("\r\n")


def only_scaffolding(repo, s):
    """True when nothing in CLAUDE.md came from the user."""
    kit = ("# " + os.path.basename(repo.root), "## Stack", "## Local environment")
    notes = ("<!-- One-line description filled", "<!-- Filled in by /fx-init")
    return all(not line or line in kit or (line.startswith(notes) and line.endswith("-->"))
               for line in (x.strip() for x in s.splitlines()))


def uninstall(repo, apply, wanted):
    version, files = installed_list(repo)
    wanted = {w.rstrip("/") for w in wanted}
    remove, keep, optional = [], [], []
    for rel, digest in sorted(files.items()):
        beside = [os.path.relpath(p, repo.root) for p in glob.glob(glob.escape(repo.p(rel)) + ".new*")]
        for extra in [rel] + sorted(p for p in beside if re.fullmatch(re.escape(rel) + r"\.new(\.\d+)?", p)):
            if not os.path.isfile(repo.p(extra)):
                continue
            if file_hash(repo.p(extra)) == digest or extra in wanted:
                remove.append(extra)
            else:
                keep.append(extra)

    claude, new_claude = repo.p("CLAUDE.md"), None
    if os.path.isfile(claude):
        s = text(claude)
        span = block_span(s)
        if span:
            s = s[:span[0]].rstrip("\n") + "\n\n" + s[span[1]:].lstrip("\n")
        if map_is_empty(s) or "map" in wanted:
            s = without_map(s)
        else:
            optional.append("map (generated repo map in CLAUDE.md)")
        empty = only_scaffolding(repo, s) and not os.path.islink(claude)
        new_claude = "" if empty else s.strip("\r\n") + "\n"

    user = ["docs/info.md", "docs/DISCLAIMER.md", ".claude/rules/git-workflow.md"]
    for path in sorted(glob.glob(glob.escape(repo.root) + "/.claude/rules/*.md")):
        if not os.path.isfile(path):
            continue
        body = text(path)
        if "fenix:generated" in body or "Generated by /fx-init" in body:
            user.append(os.path.relpath(path, repo.root))
    for rel in user:
        if os.path.isfile(repo.p(rel)):
            (remove if rel in wanted else optional).append(rel)
    tasks = repo.p("tasks")
    if os.path.isdir(tasks):
        if set(os.listdir(tasks)) <= {".gitkeep"}:
            if os.listdir(tasks):
                remove.append("tasks/.gitkeep")
        elif "tasks" in wanted:
            remove.append("tasks/")
        else:
            optional.append("tasks/ (your task history)")

    print("Fenix %s uninstall %s" % (version, "" if apply else "(preview, nothing changed)"))
    for title, items in (("Remove", remove), ("Keep, you changed them (--remove <path> to delete)", keep),
                         ("Keep, yours (--remove <name> to delete)", optional)):
        print(title + ":")
        for item in items or ["(none)"]:
            print("  " + item)
    if new_claude is not None:
        print("CLAUDE.md: %s" % ("delete (nothing of yours in it)" if not new_claude else "remove the Fenix block, keep the rest"))
    if os.path.isdir(repo.p(BACKUP)):
        print("%s/ is kept. Delete it yourself when you no longer need it." % BACKUP)
    known = set(files) | set(remove) | set(keep) | set(user) | {"map", "tasks"}
    for name in sorted(wanted - known):
        print("Unknown --remove name, ignored: %s" % name)
    if not apply:
        return

    # CLAUDE.md first, with a copy: you may have written inside the Fenix block.
    if new_claude is not None:
        target = claude_target(repo)
        repo.backup_tag = version
        if new_claude != text(repo.p(target)):
            repo.backup(target)
            if new_claude:
                repo.write(target, encode(new_claude))
            else:
                repo.remove("CLAUDE.md")
    self_ = ".claude/hooks/fx-kit.py"
    for rel in sorted(remove, key=lambda r: r == self_):
        if rel == "tasks/" and not os.path.islink(repo.p("tasks")):
            checkpoint()
            shutil.rmtree(repo.p("tasks"))
        else:
            repo.remove(rel.rstrip("/"))
    repo.remove(LIST)
    for d in (".claude/hooks", ".claude/agents", ".claude/commands", ".claude/rules", ".claude",
              "docs-meta/templates", "docs-meta", "docs", "tasks"):
        repo.prune(d)
    print("Done.")


def main():
    ap = argparse.ArgumentParser(prog="fx-kit")
    ap.add_argument("command", choices=("list", "install", "status", "uninstall"))
    ap.add_argument("--repo", default=".")
    ap.add_argument("--kit")
    ap.add_argument("--version")
    ap.add_argument("--skip", action="append", default=[])
    ap.add_argument("--replace", action="append", default=[])
    ap.add_argument("--skip-all", action="store_true")
    ap.add_argument("--replace-all", action="store_true")
    ap.add_argument("--without-backup", action="store_true")
    ap.add_argument("--old-claude", choices=("keep", "skip"))
    ap.add_argument("--old-sections", choices=("keep", "drop"))
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--remove", action="append", default=[])
    a = ap.parse_args()

    if a.command == "list":
        print(a.version)
        for rel, src in sorted(layout(a.kit).items()):
            print("%s  %s" % (file_hash(os.path.join(a.kit, src)), rel))
        return
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(errors="replace")
    repo = Repo(a.repo)
    try:
        if a.command == "install":
            install(repo, os.path.abspath(a.kit), {"skip": set(a.skip), "replace": set(a.replace),
                                                  "skip_all": a.skip_all, "replace_all": a.replace_all,
                                                  "without_backup": a.without_backup,
                                                  "old_claude": a.old_claude, "old_sections": a.old_sections})
        elif a.command == "status":
            status(repo)
        else:
            uninstall(repo, a.apply, a.remove)
    except (Stop, OSError) as e:
        print("fx-kit: %s" % e, file=sys.stderr)
        sys.exit(1)
    finally:
        if repo.notes:
            print("Check these:")
            for n in repo.notes:
                print("  - " + n)


if __name__ == "__main__":
    main()

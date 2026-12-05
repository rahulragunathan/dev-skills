#!/usr/bin/env python3
"""Check that the names a project's Markdown docs mention still exist.

Advisory: it lists what it cannot find, and each item is fixed or marked with
`<!-- name-check: ignore NAME ... -->` on the line above. It cannot catch a
false claim, and it never runs a program it reads about: a flag is checked
against the source of the repo script that owns it, and flags of external
tools are not checked at all.

Usage:
    name_check.py [--root DIR] [FILE ...]

Exit 0 when nothing is missing, 1 when something is, 2 on a usage error or a
root that is not a git repository.
"""
from __future__ import annotations

import argparse
import collections
import fnmatch
import os
import pathlib
import posixpath
import re
import shutil
import subprocess
import sys
import urllib.parse

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
# SECRET_NAMES is re-exported for the test that keeps it equal to capture.sh's list.
from roadmap import FILES, FRAGMENT, LINK, SECRET_NAMES, credential_shaped, fenced_lines  # noqa: E402,F401

Finding = collections.namedtuple("Finding", "path line kind name reason")

WINDOWS = os.name == "nt"

INTERPRETERS = {"python3", "python", "bash", "sh", "node"}
ID = re.compile(rf"({'|'.join(FILES)})-\d+")
# An ID is declared by its entry's anchor in a detail file, or named in CHANGELOG.
ID_ANCHOR = re.compile(rf"""<a\s+id=["']((?:{'|'.join(FILES).lower()})-\d+)["']""")
ID_WORD = re.compile(rf"(?<![\w-])(?:{'|'.join(FILES)})-\d+(?![\w-])")
FLAG = re.compile(r"(--[A-Za-z0-9][\w-]*)(=\S*)?")
BARE = re.compile(r"[A-Za-z][\w.+-]*")
# A trailing line, range, symbol or line-anchor suffix: `x.py:12`, `x.py::test`.
SUFFIX = re.compile(r"(::[\w.\[\]-]+|:\d+(-\d+)?|#L\d+(-L?\d+)?)$")
NOT_A_PATH = set("$~<>*{}|;()[]")
SCHEME = re.compile(r"[A-Za-z][A-Za-z0-9+.-]*:")
QUOTE = re.compile(r"^\s*(>\s?)+")
IGNORE = re.compile(r"<!--\s*name-check:\s*ignore\s+(.+?)\s*-->")
REFDEF = re.compile(r"^ {0,3}\[[^\]]+\]:\s*<?([^\s>]+)>?")
REFDEF_LABEL = re.compile(r"^ {0,3}\[([^\]]+)\]:\s*(?!<>\s*$)\S")   # a definition has a destination
# A full or collapsed reference, [text][label] or [label][]; a shortcut [label] reads as prose.
REFUSE = re.compile(r"(?<![\w\]])\[([^\[\]\n]+)\]\[([^\[\]\n]*)\]")  # not an index like a[0][1]
# A script named without a folder: matched against tracked basenames.
SCRIPT_NAME = re.compile(r"[\w.-]+\.(?:py|sh)")
# The plugin's own root, as the skills spell it in commands.
PLUGIN_ROOT = re.compile(r"^\$\{?CLAUDE_PLUGIN_ROOT\}?/")
# `${SKILL_DIR}`, optionally with a `:?message` guard: the folder holding the doc that names it.
# Interpreter options whose value is the next word, so it is not the script.
# Per interpreter: the options whose value is the next word, and the options after which the
# command runs a module or a string rather than a script file. A shell's -e is errexit.
OPTION_WITH_VALUE = {"python3": {"-W", "-X"}, "python": {"-W", "-X"}, "node": {"-r", "--require"},
                     "bash": {"-o"}, "sh": {"-o"}}
MODE_SWITCH = {"python3": {"-m", "-c"}, "python": {"-m", "-c"}, "node": {"-e", "-p"},
               "bash": {"-c"}, "sh": {"-c"}}
SKILL_DIR = re.compile(r"^\$\{SKILL_DIR(?::\?[^}]*)?\}/")
HEADING = re.compile(r"^ {0,3}#{1,6}\s+(.*?)\s*#*\s*$")
HTML_ID = re.compile(r"""\b(?:id|name)=["']([^"']+)["']""")
DETAIL_FILES = {prefix: f"docs/{name}" for prefix, name in FILES.items()}


class NotARepo(Exception):
    pass


def in_scope(rel: str) -> bool:
    """Current docs only. CHANGELOG, dated plans and specs record history;
    templates link to the layout they are set up into, not to their neighbours;
    and Markdown under a tests/ folder is test input, except its README."""
    name = rel.rsplit("/", 1)[-1]
    test_input = "tests" in rel.split("/")[:-1] and name != "README.md"
    return (rel.endswith(".md") and name != "CHANGELOG.md" and not name.endswith("-template.md")
            and not test_input
            and not rel.startswith(("docs/superpowers/plans/", "docs/superpowers/specs/")))


def flag_name(word: str) -> str | None:
    m = FLAG.fullmatch(word)
    return m[1] if m else None


class Repo:
    def __init__(self, root: pathlib.Path):
        self.root = root.resolve()
        # core.fsmonitor names a program git would run while reading the index.
        out = subprocess.run(["git", "-c", "core.fsmonitor=false", "-C", str(self.root),
                              "ls-files", "-z"], capture_output=True, text=True,
                              encoding="utf-8")
        if out.returncode != 0:
            raise NotARepo(f"not a git repository: {root}")
        self.tracked = [p for p in out.stdout.split("\0") if p]
        self.tops = {p.split("/", 1)[0] for p in self.tracked}
        self.by_basename: dict[str, list[str]] = collections.defaultdict(list)
        for p in self.tracked:
            self.by_basename[p.rsplit("/", 1)[-1]].append(p)
        self.basenames = set(self.by_basename)
        self._text: dict[str, str | None] = {}
        self._anchors: dict[str, set[str]] = {}
        self._code: str | None = None
        # A declaration is a visible anchor in its own detail file, not an example.
        self.ids = {m[1].upper() for prefix, f in DETAIL_FILES.items()
                    for line in visible_lines(self.text(f) or "")
                    for m in [ID_ANCHOR.match(blank_spans(line))]
                    if m and m[1].upper().startswith(prefix + "-")}
        self.ids |= set(ID_WORD.findall(self.text("CHANGELOG.md") or ""))

    def inside(self, rel: str) -> bool:
        """True when the path, with every symlink on the way resolved, is in the root.
        A tracked symlink to a folder elsewhere does not make what is under it ours."""
        full = os.path.realpath(os.path.join(self.root, rel))
        return full == str(self.root) or full.startswith(str(self.root) + os.sep)

    def through_symlink(self, rel: str) -> bool:
        """True when the path, or any folder on the way to it from the root, is a symlink.
        Compared part by part, not by realpath, which on Windows also expands short names. On
        Windows a backslash separates parts too; on POSIX it is part of a file name."""
        path = self.root
        for part in re.split(r"[\\/]" if WINDOWS else "/", rel):
            path = path / part
            if path.is_symlink():
                return True
        return False

    def present(self, rel: str) -> bool:
        """Inside the root and on disk; a symlink counts without being followed."""
        return self.inside(rel) and os.path.lexists(os.path.join(self.root, rel))

    def text(self, rel: str) -> str | None:
        """A file's text, or None for anything the check must not open: a
        symlink, a non-regular or binary file, a credential-shaped path, or a
        path outside the root."""
        if rel not in self._text:
            self._text[rel] = self._read(rel)
        return self._text[rel]

    def _read(self, rel: str) -> str | None:
        path = self.root / rel
        # Any symlink on the way, not only the last one, could lead to a
        # credential-shaped folder under a harmless name. The metadata lookups
        # can fail too, on a folder without search permission.
        try:
            if (not self.inside(rel) or credential_shaped(rel)
                    or self.through_symlink(rel) or not path.is_file()):
                return None
            data = path.read_bytes()
        except OSError:
            return None
        if b"\0" in data[:8192]:
            return None
        return data.decode("utf-8", errors="replace")

    def scripts_named(self, name: str) -> list[str]:
        """Tracked files with this basename."""
        return self.by_basename.get(name, [])

    def code(self) -> str:
        """The text of every readable tracked file that is not Markdown, which
        is where a subcommand a doc names would be defined."""
        if self._code is None:
            self._code = "\n".join(self.text(p) or "" for p in self.tracked if not p.endswith(".md"))
        return self._code

    def anchors(self, rel: str) -> set[str]:
        if rel not in self._anchors:
            found: set[str] = set()
            seen: collections.Counter[str] = collections.Counter()
            for line in visible_lines(self.text(rel) or ""):
                m = HEADING.match(line)
                if m:
                    slug = slugify(m[1])
                    found.add(f"{slug}-{seen[slug]}" if seen[slug] else slug)
                    seen[slug] += 1
                found.update(HTML_ID.findall(blank_spans(line)))
            self._anchors[rel] = found
        return self._anchors[rel]


def blank_spans(line: str) -> str:
    """The line with code spans blanked, so an example is not read as markup
    and the columns of everything else stay where they were."""
    return FRAGMENT.sub(lambda m: " " * len(m[0]), line)


def slugify(heading: str) -> str:
    """GitHub's heading anchor: link text kept, punctuation dropped, spaces to hyphens."""
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading).lower()
    text = "".join(c for c in text if c.isalnum() or c in " -_")
    return text.replace(" ", "-")


def visible_lines(text: str) -> list[str]:
    """The document's lines with fenced blocks and HTML comments blanked, so
    line numbers still match. Fences inside blockquotes count too, which is why
    the quote markers are stripped before roadmap.py's fence tracker reads them.
    Ignore directives survive."""
    lines = text.splitlines()
    fenced = fenced_lines("\n".join(QUOTE.sub("", line) for line in lines))
    out, comment = [], False
    for line, in_fence in zip(lines, fenced):
        if in_fence:
            out.append("")
            continue
        # Comment markers are found with code spans blanked out, so a
        # backticked `<!--` is text, not the start of a comment.
        masked = blank_spans(line)
        if comment:
            end = masked.find("-->")
            if end < 0:
                out.append("")
                continue
            comment, line, masked = False, line[end + 3:], masked[end + 3:]
        if not IGNORE.search(masked):
            while (start := masked.find("<!--")) >= 0:
                end = masked.find("-->", start + 4)
                if end < 0:
                    line, comment = line[:start], True
                    break
                line, masked = line[:start] + line[end + 3:], masked[:start] + masked[end + 3:]
        out.append(line)
    return out


# Marks a path written from "$CLAUDE_PLUGIN_ROOT/...": it is read from the root only.
ROOTED = "\0root/"
# Marks a path written from "${SKILL_DIR}/...": it is read from the doc's own folder only.
SKILLED = "\0skill/"


def path_token(token: str) -> str | None:
    """The path a backticked token names, or None when it is not path-shaped."""
    token = SUFFIX.sub("", token.strip("\"'"))
    # A prefixed path is resolved from its marker's base, so it needs no slash of its own.
    marker = ""
    for prefix, mark in ((SKILL_DIR, SKILLED), (PLUGIN_ROOT, ROOTED)):
        found = prefix.match(token)
        if found:
            token, marker = token[found.end():], mark
            break
    if (not token or ("/" not in token and not marker) or token.startswith("/") or "//" in token
            or "..." in token.split("/")          # an elided path, `skills/...`
            or SCHEME.match(token) or NOT_A_PATH & set(token)):
        return None
    return marker + token


def locate(repo: Repo, token: str | None, doc_dir: str) -> str | None:
    """The repo-relative path a path token means, or None when it does not read
    as a path here. A path must start at `.`, `..`, a folder beside the doc or a
    top-level entry, which keeps `N/A`, `origin/main` or an example like
    `auth/token.py` from being taken for one. It resolves from the doc's folder
    first, then from the root."""
    if not token:
        return None
    if token.startswith(ROOTED):
        return posixpath.normpath(token[len(ROOTED):])
    if token.startswith(SKILLED):
        # A path that climbs out of the repository is returned as it is, so it is reported missing.
        return posixpath.normpath(posixpath.join(doc_dir, token[len(SKILLED):]))
    first = token.split("/", 1)[0]
    from_doc = posixpath.normpath(posixpath.join(doc_dir, token))
    if first in (".", "..") or repo.present(posixpath.join(doc_dir, first)):
        if repo.present(from_doc) or first not in repo.tops:
            return from_doc
    if first in repo.tops:
        return posixpath.normpath(token)
    return None


def label_key(label: str) -> str:
    """A reference label as CommonMark compares it: whitespace runs collapsed, case folded."""
    return re.sub(r"\s+", " ", label.strip()).casefold()


def check_doc(repo: Repo, rel: str) -> list[Finding]:
    findings: list[Finding] = []
    doc_dir = posixpath.dirname(rel)
    ignored: set[str] = set()
    lines = visible_lines(repo.text(rel) or "")
    # Matched on the blanked line, so brackets inside code spans are ignored, but read from
    # the text itself: a backticked label would otherwise blank to "".
    labels = {label_key(line[m.start(1):m.end(1)]) for line in lines
              for m in [REFDEF_LABEL.match(blank_spans(line))] if m}
    for number, line in enumerate(lines, 1):
        here, ignored = ignored, set()
        # The directive must sit outside a code span; the names it lists may be
        # backticked, so they are read from the same place in the raw line.
        directive = IGNORE.search(blank_spans(line))
        if directive:
            raw = IGNORE.match(line, directive.start())
            ignored = set(raw[1].replace("`", " ").split()) if raw else set()
            continue
        found: list[tuple] = []
        scripts, lone_flags = [], []
        for m in FRAGMENT.finditer(line):
            words = m[2].split()
            if not words:
                continue
            if len(words) > 1:
                script = check_command(repo, words, doc_dir, found)
                if script:
                    scripts.append(script)
            elif ID.fullmatch(words[0]):
                if words[0] not in repo.ids:
                    found.append(("id", words[0], ""))
            elif flag := flag_name(words[0]):
                lone_flags.append(flag)
            elif SCRIPT_NAME.fullmatch(words[0]):
                # A bare script name is never reported missing on its own, since
                # prose names files in other projects; one that resolves binds the
                # line's lone flags.
                named = repo.scripts_named(words[0])
                if len(named) == 1:
                    scripts.append(named[0])
            else:
                path = locate(repo, path_token(words[0]), doc_dir)
                if path and not repo.inside(path):
                    found.append(("path", words[0], "outside the repository"))
                elif path and not repo.present(path):
                    found.append(("path", words[0], ""))
        # A lone flag is checked only against a repo script named on the same line.
        for flag in lone_flags:
            if scripts and not any(defines(repo.text(s), flag) for s in scripts):
                found.append(("flag", flag, ""))

        prose = blank_spans(line)
        targets = [m[1] or m[2] for m in LINK.finditer(prose)]
        ref = REFDEF.match(prose)
        if ref:
            targets.append(ref[1])
        for target in targets:
            found.extend(check_link(repo, target, rel, doc_dir))
        for use in REFUSE.finditer(prose):
            # [text][label], or [label][] when the second part is empty.
            group = 2 if use.end(2) > use.start(2) else 1
            label = line[use.start(group):use.end(group)].strip()
            if label_key(label) not in labels:
                found.append(("link", f"[{label}]", "no definition in this doc"))
        findings += [Finding(rel, number, *f) for f in found if f[1] not in here]
    return findings


def check_command(repo, words, doc_dir, found) -> str | None:
    """A command span: its program must exist, and a repo script's flags must
    appear in its source. Returns the script it names, if any. Anything that
    does not look like a command is prose and is not checked."""
    first = words[0]
    script = locate(repo, path_token(first), doc_dir)
    args = words[1:]
    if not script and first in INTERPRETERS:
        # Skip the interpreter's own options, such as `python3 -I`, to reach the script. An
        # option that takes a value (`-W error`, `-o pipefail`) skips its value too; `--` ends
        # the options; a mode switch (`-m`, `-c`, `-e`) means no script file follows.
        at, ended = 1, False
        while at < len(words) and words[at].startswith("-") and words[at] not in MODE_SWITCH[first]:
            if words[at] == "--":
                at, ended = at + 1, True
                break
            at += 2 if words[at] in OPTION_WITH_VALUE[first] else 1
        if at < len(words) and (ended or not words[at].startswith("-")):
            operand = locate(repo, path_token(words[at]), doc_dir)
            if operand:
                first, script, args = words[at], operand, words[at + 1:]
            elif SCRIPT_NAME.fullmatch(words[at]):
                first, args = words[at], words[at + 1:]
    if not script and SCRIPT_NAME.fullmatch(first):
        # `python3 roadmap.py` or `roadmap.py run`: one tracked file of that name is
        # the script; none is a missing command; two cannot be told apart.
        named = repo.scripts_named(first)
        if not named:
            found.append(("command", first, ""))
            return None
        if len(named) > 1:
            return None
        script = named[0]
    if not script:
        if (BARE.fullmatch(first) and words[1].startswith("--") and not shutil.which(first)
                and first not in repo.basenames
                and not re.search(rf"(?<![\w-]){re.escape(first)}(?![\w-])", repo.code())):
            found.append(("command", first, ""))
        return None
    if not repo.inside(script):
        found.append(("command", first, "outside the repository"))
        return None
    if not repo.present(script):
        found.append(("command", script, ""))
        return None
    source = repo.text(script)
    for word in args:
        flag = flag_name(word)
        if flag and not defines(source, flag):
            found.append(("flag", flag, ""))
    return script


def defines(source: str | None, flag: str) -> bool:
    """The flag appears whole in the script: --format is not --format-long."""
    return bool(source) and re.search(rf"(?<![\w-]){re.escape(flag)}(?![\w-])", source) is not None


def check_link(repo, target, rel, doc_dir) -> list[tuple]:
    if not target or SCHEME.match(target):
        return []
    path, _, anchor = urllib.parse.unquote(target).partition("#")
    path = path.split("?", 1)[0]
    # A leading / is resolved from the repository root, as GitHub does.
    base = "" if path.startswith("/") else doc_dir
    full = posixpath.normpath(posixpath.join(base, path.lstrip("/"))) if path else rel
    if not repo.inside(full):
        return [("link", target, "outside the repository")]
    if not repo.present(full):
        return [("link", target, "")]
    if anchor and full.endswith(".md") and anchor not in repo.anchors(full):
        return [("anchor", target, "")]
    return []


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


def main() -> int:
    utf8_stdio()
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--root", type=pathlib.Path, default=pathlib.Path("."))
    ap.add_argument("files", nargs="*", help="docs to check, relative to the root")
    args = ap.parse_args()
    try:
        repo = Repo(args.root)
    except NotARepo as exc:
        print(exc, file=sys.stderr)
        return 2
    named = [posixpath.normpath(f.replace(os.sep, "/")) for f in args.files]
    unknown = [f for f in named if f not in repo.tracked or not f.endswith(".md")]
    if unknown:
        print(f"not a tracked Markdown file: {', '.join(unknown)}", file=sys.stderr)
        return 2
    unreadable = [f for f in named if repo.text(f) is None]
    if unreadable:
        print(f"cannot read: {', '.join(unreadable)}", file=sys.stderr)
        return 2
    docs = [f for f in (named or repo.tracked) if in_scope(f)]
    skipped = [f for f in docs if repo.text(f) is None]
    docs = [f for f in docs if f not in skipped]
    findings = [f for rel in docs for f in check_doc(repo, rel)]
    for f in findings:
        print(f"{f.path}:{f.line}: missing {f.kind} {f.name}" + (f" — {f.reason}" if f.reason else ""))
    if skipped:
        # The rest was checked, but the run is incomplete: say so, and fail as one.
        print(f"cannot read: {', '.join(skipped)} (not checked)", file=sys.stderr)
        return 2
    return 1 if findings else 0


if __name__ == "__main__":
    raise SystemExit(main())

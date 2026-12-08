#!/usr/bin/env python3
"""Write HEAD's regular files into an empty folder, or remove such an export.

    python3 -I -X utf8 codex_root_export.py <dest> [--exclude PATH]...
    python3 -I -X utf8 codex_root_export.py --remove <dest>

Run from the repository root; codex-root.sh calls it after its own checks. <dest> exists and is
empty. The exporter moves into <dest>'s parent and runs git with -C pointing at the repository,
never from inside it: on Windows, CreateProcess looks for a bare program name in the calling
process's own working folder before PATH, so a git.exe committed to the repository would run.
A child's cwd= does not change that search, so the move is os.chdir. Exit 0 on success; 1 with
the reason on stderr, after removing <dest> and anything written into it; 64 on usage.

The export writes a marker file, .codex-root-export, before any blob. --remove removes only an
empty folder or one holding that marker, so a wrong path cannot remove the scratchpad. It
refuses a <dest> that is itself a link or a Windows junction, `link/.` included, or that holds
`..`, which abspath would fold by name rather than by where it leads. A linked parent is
followed: what it reaches is removed only if it holds the marker.

Every path in HEAD's tree is checked before anything is written, and the export is refused for:

- everywhere, a component that is `.`, `..` or `.git` in any case, or holds a control
  character, or a name that is not UTF-8;
- on Windows, a component that holds `\\` or one of `< > : " | ? *`, ends in a dot or a space,
  or whose stem is a device name (`CON`, `nul.md`, `COM1.txt`, ...). Written through a `\\?\\`
  path such a name is stored, but a reviewer that opens files without that prefix cannot read
  it, so the check after writing does not cover these.

After writing, the export is listed back and refused unless every file git names is stored under
exactly that name. The destination's filesystem decides, not the OS: a case-folding folder
merges `Guide/a` and `guide/b`, and a FAT or SMB mount drops a trailing dot, wherever it is
mounted. A case-sensitive folder on macOS stores both.

Paths under an exclusion are neither checked nor written. Symlinks and submodules are checked like
any other path, then omitted and named on stderr. On Windows every write and removal goes through a `\\\\?\\` path, so a file deeper
than 260 characters is written, and removed, like any other.
"""
from __future__ import annotations

import os
import re
import shutil
import stat
import subprocess
import sys

WINDOWS = os.name == "nt"
CONTROL = re.compile(r"[\x00-\x1f\x7f]")
MARKER = ".codex-root-export"
FORBIDDEN = re.compile(r'[\\<>:"|?*]')
DEVICE = re.compile(r"(?i)(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])(\..*)?")


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


class Refused(Exception):
    pass


def long_path(path: str) -> str:
    """path in the form Windows accepts past 260 characters; unchanged elsewhere."""
    if not WINDOWS:
        return path
    path = os.path.abspath(path)
    if path.startswith("\\\\?\\"):
        return path
    if path.startswith("\\\\"):
        return "\\\\?\\UNC\\" + path[2:]
    return "\\\\?\\" + path


def component_problem(part: str) -> str | None:
    if part in (".", "..") or part.lower() == ".git":
        return "is a reserved name"
    if CONTROL.search(part):
        return "holds a control character"
    if not WINDOWS:
        return None
    if FORBIDDEN.search(part):
        return "holds a character Windows cannot store (\\ < > : \" | ? *)"
    if part.endswith((".", " ")):
        return "ends in a dot or a space, which most Windows programs cannot open"
    if DEVICE.fullmatch(part):
        return "is a Windows device name"
    return None


def excluded(path: str, exclusions: list[str]) -> bool:
    return any(path == e or path.startswith(e.rstrip("/") + "/") for e in exclusions)


def tree(repo: str, exclusions: list[str]) -> list[tuple[str, str, str]]:
    """(path, mode, blob id) for each regular file to write, after checking every path."""
    records = subprocess.run(["git", "-C", repo, "ls-tree", "-rz", "--full-tree", "HEAD"],
                             capture_output=True, check=True).stdout.split(b"\0")
    files = []
    for record in filter(None, records):
        metadata, raw = record.split(b"\t", 1)
        mode, _kind, oid = metadata.decode("ascii").split()
        try:
            path = raw.decode("utf-8")
        except UnicodeDecodeError:
            raise Refused(f"refusing {raw!r}: the name is not UTF-8") from None
        if excluded(path, exclusions):
            continue
        parts = path.split("/")
        for part in parts:
            problem = component_problem(part)
            if problem:
                raise Refused(f"refusing {path!r}: {part!r} {problem}")
        if mode not in ("100644", "100755"):
            print(f"OMITTED non-regular tracked path: {path!r}", file=sys.stderr)
            continue
        files.append((path, mode, oid))
    return files


def export(repo: str, dest: str, exclusions: list[str]) -> None:
    files = tree(repo, exclusions)
    root = long_path(dest)
    with open(os.path.join(root, MARKER), "w", encoding="utf-8", newline="\n") as f:
        f.write("A Codex export of HEAD. Remove it with codex-root.sh --remove.\n")
    # One git process for every blob: a process per file costs seconds on Windows.
    with subprocess.Popen(["git", "-C", repo, "cat-file", "--batch"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as git:
        for path, mode, oid in files:
            git.stdin.write(oid.encode("ascii") + b"\n")
            git.stdin.flush()
            header = git.stdout.readline().split()   # <oid> blob <size>
            if len(header) != 3 or header[1] != b"blob":
                raise Refused(f"git cat-file could not read {path!r}")
            content = git.stdout.read(int(header[2]))
            git.stdout.read(1)   # the newline after each object
            target = os.path.join(root, *path.split("/"))
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "wb") as f:
                f.write(content)
            os.chmod(target, 0o755 if mode == "100755" else 0o644)
        git.stdin.close()
    check_stored(root, [path for path, _mode, _oid in files])


def check_stored(root: str, paths: list[str]) -> None:
    """Refuse unless each of these files is in the export under its own name."""
    stored = set()
    for folder, _dirs, names in os.walk(root):
        rel = os.path.relpath(folder, root)
        prefix = "" if rel == "." else rel.replace(os.sep, "/") + "/"
        stored.update(prefix + name for name in names)
    missing = set(paths) - stored
    if missing:
        raise Refused(f"refusing {min(missing)!r}: the destination did not store it under that name"
                      " (its filesystem folds case or rewrites names)")


def is_link(path: str) -> bool:
    """True for a symlink, and on Windows for a junction, which islink misses before 3.12."""
    if os.path.islink(path):
        return True
    return WINDOWS and bool(os.lstat(path).st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def remove(dest: str) -> None:
    def writable(function, path, _exc):   # a read-only file blocks removal on Windows
        if function not in (os.unlink, os.rmdir):   # never report another failure as removed
            raise OSError(f"cannot remove {path}")
        os.chmod(path, stat.S_IWRITE)
        function(path)
    if ".." in re.split(r"[\\/]", dest):
        raise OSError(f"{dest} holds '..'; name the export directly")
    path = long_path(os.path.abspath(dest))   # abspath folds link/. into link
    if not os.path.lexists(path):
        return
    if is_link(path):
        raise OSError(f"{dest} is a link or junction; refusing to remove through it")
    marker = os.path.join(path, MARKER)
    marked = os.path.isfile(marker) and not is_link(marker)   # isfile follows a link
    if not marked:
        with os.scandir(path) as entries:
            empty = next(entries, None) is None
    if not marked and not empty:
        raise OSError(f"{dest} is not an export (it holds no {MARKER}); refusing to remove it")
    if sys.version_info >= (3, 12):   # onerror, the 3.9 name, warns from 3.12
        shutil.rmtree(path, onexc=writable)
    else:
        shutil.rmtree(path, onerror=writable)


def main(argv: list[str]) -> int:
    utf8_stdio()
    if len(argv) == 2 and argv[0] == "--remove":
        try:
            remove(argv[1])
        except OSError as exc:
            print(f"cannot remove {argv[1]}: {exc}", file=sys.stderr)
            return 1
        return 0
    dest, rest = (argv[0], argv[1:]) if argv else ("", [])
    flags, exclusions = rest[0::2], rest[1::2]
    if not dest or dest.startswith("-") or len(flags) != len(exclusions) \
            or any(flag != "--exclude" for flag in flags):
        print("usage: codex_root_export.py <dest> [--exclude PATH]... | --remove <dest>",
              file=sys.stderr)
        return 64
    repo, dest = os.getcwd(), os.path.abspath(dest)
    try:
        os.chdir(os.path.dirname(dest))   # not cwd=: see the docstring
        export(repo, dest, exclusions)
    except (Refused, OSError, subprocess.CalledProcessError) as exc:
        print(str(exc), file=sys.stderr)
        try:
            remove(dest)
        except OSError as cleanup:
            print(f"cannot remove the partial export {dest}: {cleanup}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Make the review scratchpad private before anything is written to it, and remove scratch folders.

    python3 -I -X utf8 scratchpad.py ensure DIR
    python3 -I -X utf8 scratchpad.py remove DIR

ensure creates DIR readable by this account alone, or checks that an existing DIR is: on POSIX a
real folder this account owns with no group or other access; on Windows a real folder (not a
junction or other reparse point) whose access list holds one entry, this account's, with nothing
inherited. Exit 0 when DIR is private; 1 with a "refused:" line when it is not or cannot be made
so; 64 on usage.

remove deletes DIR. It is a backstop: deadline.py ends a reviewer's whole process tree, but a
folder some other process still holds is left with a note on stderr after three tries, never an
error. The caller's result is already in, and failing here would report a review that ran as one
that did not. Windows lets the files inside go, so what stays is the empty folder. Exit 0.

The scratchpad holds the material sent to the reviewers and their answers. On Windows `mkdir -m`
is ignored and a new folder inherits its parent's entries, so the lock is set here with icacls.
"""
from __future__ import annotations

import os
import shutil
import stat
import subprocess
import sys
import time

WINDOWS = os.name == "nt"


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


class Refused(Exception):
    pass


def system_program(name: str) -> str:
    """A Windows tool from System32 by its full path, so a planted copy on PATH is never run."""
    return os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", name)


def windows_run(*argv: str) -> str:
    done = subprocess.run(list(argv), capture_output=True, stdin=subprocess.DEVNULL)
    # These tools print in the console's OEM code page.
    out = done.stdout.decode("oem", errors="replace").replace("\r\n", "\n")
    if done.returncode != 0:
        err = done.stderr.decode("oem", errors="replace").strip()
        raise Refused(f"{os.path.basename(argv[0])} failed: {err or out.strip()}")
    return out


def windows_account() -> tuple[str, str]:
    """This account's name and SID, from whoami."""
    line = windows_run(system_program("whoami.exe"), "/user", "/fo", "csv", "/nh").strip()
    fields = [f.strip('"') for f in line.split('","')]
    if len(fields) != 2 or not fields[1].startswith("S-"):
        raise Refused(f"cannot read this account's SID from whoami: {line!r}")
    return fields[0], fields[1]


def windows_entries(path: str) -> list[str]:
    """The access entries icacls lists for path, as "name:(flags)" strings."""
    out = windows_run(system_program("icacls.exe"), path)
    lines = out.split("\n")
    if not lines[0].startswith(path):
        raise Refused(f"cannot read the access list of {path}")
    first = lines[0][len(path):].strip()
    entries = [first] if first else []
    for line in lines[1:]:
        if not line.strip():
            break   # a blank line ends the list; the summary line follows it
        entries.append(line.strip())
    return entries


def check_windows(path: str, account: tuple[str, str] | None = None) -> None:
    attributes = os.lstat(path).st_file_attributes
    if attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise Refused(f"{path} is a junction or link")
    if not attributes & stat.FILE_ATTRIBUTE_DIRECTORY:
        raise Refused(f"{path} is not a folder")
    name, _ = account or windows_account()
    entries = windows_entries(path)
    owner = name.lower() + ":"
    if len(entries) != 1 or not entries[0].lower().startswith(owner) or "(I)" in entries[0]:
        raise Refused(f"{path} is open to more than this account: " + "; ".join(entries))


def check_posix(path: str) -> None:
    st = os.lstat(path)
    if stat.S_ISLNK(st.st_mode):
        raise Refused(f"{path} is a link")
    if not stat.S_ISDIR(st.st_mode):
        raise Refused(f"{path} is not a folder")
    if st.st_uid != os.getuid():
        raise Refused(f"{path} belongs to another account")
    if st.st_mode & 0o077:
        raise Refused(f"{path} is open to group or others (mode {stat.S_IMODE(st.st_mode):o})")


def ensure(path: str) -> None:
    path = os.path.abspath(path)
    account = windows_account() if WINDOWS else None
    if not os.path.lexists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        try:
            os.mkdir(path, 0o700)
        except FileExistsError:
            pass   # made by someone else in between: checked below like any existing folder
        else:
            if account:
                windows_run(system_program("icacls.exe"), path, "/inheritance:r",
                            "/grant:r", f"*{account[1]}:(OI)(CI)F")
    if account:
        check_windows(path, account)
    else:
        check_posix(path)


def remove(path: str) -> None:
    reason: OSError | None = None
    for attempt in range(3):
        try:
            shutil.rmtree(path)
            return
        except FileNotFoundError:
            return
        except OSError as exc:
            reason = exc
            if attempt < 2:
                time.sleep(0.2)
    print(f"note: could not remove {path}: {reason}", file=sys.stderr)


def main(argv: list[str]) -> int:
    utf8_stdio()
    if len(argv) != 2 or argv[0] not in ("ensure", "remove") or not argv[1]:
        print("usage: scratchpad.py ensure|remove DIR", file=sys.stderr)
        return 64
    if argv[0] == "remove":
        remove(argv[1])
        return 0
    try:
        ensure(argv[1])
    except (Refused, OSError) as exc:
        print(f"refused: {exc}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

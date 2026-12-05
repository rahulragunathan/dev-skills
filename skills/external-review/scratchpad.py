#!/usr/bin/env python3
"""Make the review scratchpad private before anything is written to it, and remove scratch folders.

    python3 -I -X utf8 scratchpad.py ensure DIR
    python3 -I -X utf8 scratchpad.py remove DIR

ensure creates DIR readable by this account alone, or checks that an existing DIR is: on POSIX a
real folder this account owns with no group or other access; on Windows a real folder (not a
junction or other reparse point) owned by this account, SYSTEM or Administrators, whose access
list grants nobody else. SYSTEM and Administrators can read any file whatever the list says, so
an ordinary private folder under %TEMP% passes. A new DIR loses its inherited entries and gets
this account's; Python may also give it explicit SYSTEM and Administrators entries. Exit 0
when DIR is private; 1 with a "refused:" line when it is not or cannot be made so; 64 on usage.

remove deletes DIR. It is a backstop: deadline.py ends a reviewer's whole process tree, but a
folder some other process still holds is left with a note on stderr after three tries, never an
error. The caller's result is already in, and failing here would report a review that ran as one
that did not. Windows lets the files inside go, so what stays is the empty folder. Exit 0.

The scratchpad holds the material sent to the reviewers and their answers. On Windows Git Bash
cannot apply `mkdir -m`, and a new folder inherits its parent's entries, so the lock is set here
with icacls. The check reads the access list as SDDL (`icacls /save`), which names every
principal by SID in any display language.
"""
from __future__ import annotations

import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time

WINDOWS = os.name == "nt"
# Principals that may hold access to a private folder besides this account, as SDDL writes them:
# SYSTEM, Administrators, OWNER RIGHTS and CREATOR OWNER (which stands for whoever creates a
# file inside). SYSTEM and Administrators can read any file whatever its list says.
WELL_KNOWN = {"SY", "S-1-5-18", "BA", "S-1-5-32-544", "OW", "S-1-3-4", "CO", "S-1-3-0"}
# One ACE: (type;flags;rights;object;inherited object;trustee[;condition]).
ACE = re.compile(r"\(([^;()]*);[^;()]*;[^;()]*;[^;()]*;[^;()]*;([^;()]*)[^()]*\)")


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


def windows_sid() -> str:
    """This account's SID, from whoami."""
    line = windows_run(system_program("whoami.exe"), "/user", "/fo", "csv", "/nh").strip()
    fields = [f.strip('"') for f in line.split('","')]
    if len(fields) != 2 or not fields[1].startswith("S-"):
        raise Refused(f"cannot read this account's SID from whoami: {line!r}")
    return fields[1]


def windows_sddl(path: str) -> str:
    """path's security descriptor as SDDL, from icacls /save (the name, then the SDDL)."""
    with tempfile.TemporaryDirectory() as tmp:
        saved = os.path.join(tmp, "acl.txt")
        windows_run(system_program("icacls.exe"), path, "/save", saved)
        # UTF-16LE, without a byte-order mark on current Windows; drop one if a release adds it.
        with open(saved, encoding="utf-16-le") as f:
            lines = [line.strip("\ufeff \t\r\n") for line in f]
        lines = [line for line in lines if line]
    if len(lines) < 2:
        raise Refused(f"cannot read the access list of {path}")
    return lines[1]


def account_names(sid: str) -> set[str]:
    """This account as SDDL may write it: its SID, or the alias SDDL uses for a built-in account
    (LA for the local Administrator, RID 500, which is who a CI runner signs in as)."""
    names = {sid}
    if sid.startswith("S-1-5-21-"):
        names |= {"500": {"LA"}, "501": {"LG"}}.get(sid.rsplit("-", 1)[1], set())
    return names


def check_windows(path: str, sid: str | None = None) -> None:
    attributes = os.lstat(path).st_file_attributes
    if attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT:
        raise Refused(f"{path} is a junction or link")
    if not attributes & stat.FILE_ATTRIBUTE_DIRECTORY:
        raise Refused(f"{path} is not a folder")
    allowed = WELL_KNOWN | account_names(sid or windows_sid())
    sddl = windows_sddl(path)
    owner = re.search(r"O:([^:()]+?)(?=[GDS]:|$)", sddl)
    if owner and owner.group(1) not in allowed - {"CO", "S-1-3-0", "OW", "S-1-3-4"}:
        raise Refused(f"{path} is owned by another account ({owner.group(1)})")
    dacl = re.search(r"D:([A-Z]*)(.*?)(?=S:[A-Z]*\(|$)", sddl)
    if not dacl:
        raise Refused(f"{path} has no access list, which grants everyone access")
    if not re.fullmatch(r"(?:\([^()]*\))*", dacl.group(2)):
        # A conditional entry nests parentheses. A private folder never carries one, and an entry
        # this check cannot read must not pass as absent.
        raise Refused(f"{path} has an access entry this check cannot read (a condition?)")
    others = sorted({trustee for kind, trustee in ACE.findall(dacl.group(2))
                     if kind.startswith(("A", "OA", "XA", "ZA")) and trustee not in allowed})
    if others:
        raise Refused(f"{path} is open to more than this account: " + ", ".join(others))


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
    sid = windows_sid() if WINDOWS else None
    if not os.path.lexists(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        try:
            # On Windows no mode: Python 3.13 turns 0o700 into explicit entries for SYSTEM and
            # Administrators, which icacls below would keep. Inherited ones it removes.
            if sid:
                os.mkdir(path)
            else:
                os.mkdir(path, 0o700)
        except FileExistsError:
            pass   # made by someone else in between: checked below like any existing folder
        else:
            if sid:
                windows_run(system_program("icacls.exe"), path, "/inheritance:r",
                            "/grant:r", f"*{sid}:(OI)(CI)F")
    if sid:
        check_windows(path, sid)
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

#!/usr/bin/env python3
"""Run one reviewer CLI under a deadline, and end its whole process tree when it is done.

    python3 -I -X utf8 deadline.py SECONDS PROGRAM [ARG]...

Exit: the program's own status; 124 after "probe timeout" on stderr when the deadline passes;
126 when it cannot be run safely; 127 when it is on no PATH entry; 64 on usage.

The tree ends however the program does: on time, late, or by a signal to deadline.py.
Reviewers start helpers of their own, and a helper left running holds the scratchpad.

- POSIX: the program leads a new session, and its process group is killed on the way out.
- Windows: deadline.py puts itself in a Job Object that kills every member when its last handle
  closes, before it starts the program, so every descendant is a member from its creation. On a
  timeout deadline.py exits 124, and the job's closing ends the tree. If the job cannot be set
  up, nothing starts.

The program runs as a native executable only. A .cmd or .bat is refused, since cmd.exe would
parse its arguments again. It is looked up on fully qualified PATH entries only, so a copy in
the current folder or on a relative entry is never run. The child inherits this process's
environment as it is: a copied env= would upper-case every name on Windows.
"""
from __future__ import annotations

import ctypes
from ctypes import wintypes   # importable on every OS; used only on Windows
import ntpath
import os
import shutil
import signal
import subprocess
import sys

WINDOWS = os.name == "nt"
JOB_OBJECT_EXTENDED_LIMIT_INFORMATION_CLASS = 9
JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000
TIMEOUT, CANNOT_RUN, NOT_FOUND, USAGE = 124, 126, 127, 64
# After a kill, how long to wait for the child to be reaped before giving up on it.
REAP_SECONDS = 5


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


class CannotRun(Exception):
    def __init__(self, message: str, code: int = CANNOT_RUN):
        super().__init__(message)
        self.code = code


def fully_qualified(folder: str) -> bool:
    """A PATH entry that names one folder wherever the process runs.

    On Windows `\\tools` (the current drive) and `C:tools` (the current folder on C:) do not,
    though os.path.isabs() accepts the first before Python 3.13. repo_manager.py keeps a copy,
    since neither module imports a sibling.
    """
    if not WINDOWS:
        return os.path.isabs(folder)
    drive, rest = ntpath.splitdrive(folder)
    if drive.startswith(("\\\\", "//")):
        return True
    return len(drive) == 2 and rest.startswith(("\\", "/"))


def path_folders() -> list[str]:
    """PATH's fully qualified entries, quotes stripped on Windows. repo_manager.py keeps a copy."""
    folders = []
    for entry in os.environ.get("PATH", "").split(";" if WINDOWS else os.pathsep):
        entry = entry.strip('"') if WINDOWS else entry
        if entry and fully_qualified(entry):
            folders.append(entry)
    return folders


BATCH_REFUSED = ("a .cmd or .bat runs through cmd.exe, which parses its arguments again; "
                 "install the CLI's native .exe")


def find_program(name: str) -> str:
    """The program's path; a name holding a separator is taken as a path."""
    if WINDOWS:
        return find_windows(name)
    if "/" in name:
        if not os.path.isfile(name):
            raise CannotRun(f"{name} does not exist", NOT_FOUND)
        return name
    found = shutil.which(name, path=os.pathsep.join(path_folders()))
    if not found:
        raise CannotRun(f"{name} is on no absolute PATH entry", NOT_FOUND)
    return found


def find_windows(name: str) -> str:
    if "/" in name or "\\" in name:
        if not os.path.splitext(name)[1] and os.path.isfile(name + ".exe"):
            name += ".exe"
        if not os.path.isfile(name):
            raise CannotRun(f"{name} does not exist", NOT_FOUND)
        if name.lower().endswith((".cmd", ".bat")):
            raise CannotRun(f"refusing {name}: {BATCH_REFUSED}")
        return name
    folders = path_folders()

    def first(suffixes):
        return next((os.path.join(f, name + x) for f in folders for x in suffixes
                     if os.path.isfile(os.path.join(f, name + x))), None)

    if os.path.splitext(name)[1]:
        found = first([""])
        if found and found.lower().endswith((".cmd", ".bat")):
            raise CannotRun(f"refusing {found}: {BATCH_REFUSED}")
    else:
        found = first([".exe", ".com"])
        batch = None if found else first([".cmd", ".bat"])
        if batch:
            raise CannotRun(f"refusing {batch}: {BATCH_REFUSED}")
    if not found:
        raise CannotRun(f"no {name}.exe on a fully qualified PATH entry", NOT_FOUND)
    return found


def run_posix(argv: list[str], seconds: float) -> int:
    pending = 0   # the first signal that arrived outside the armed window
    armed = False

    def on_signal(signum, frame):
        # Outside the armed window a signal only records itself, so it can never land between
        # starting the child and recording it, or in the middle of ending its group.
        nonlocal pending
        if not armed:
            pending = pending or signum
            return
        raise SystemExit(128 + signum)

    for signum in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(signum, on_signal)
    process = subprocess.Popen(argv, start_new_session=True)
    code = None
    try:
        armed = True
        if pending:
            raise SystemExit(128 + pending)
        try:
            code = process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            print("probe timeout", file=sys.stderr)
            code = TIMEOUT
    finally:
        armed = False
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass   # the group is already gone
        try:
            process.wait(timeout=REAP_SECONDS)
        except subprocess.TimeoutExpired:
            pass
    if pending:
        return 128 + pending
    return code


class Basic(ctypes.Structure):
    _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64),
                ("PerJobUserTimeLimit", ctypes.c_int64),
                ("LimitFlags", wintypes.DWORD),
                ("MinimumWorkingSetSize", ctypes.c_size_t),
                ("MaximumWorkingSetSize", ctypes.c_size_t),
                ("ActiveProcessLimit", wintypes.DWORD),
                ("Affinity", ctypes.c_size_t),
                ("PriorityClass", wintypes.DWORD),
                ("SchedulingClass", wintypes.DWORD)]


class IoCounters(ctypes.Structure):
    _fields_ = [(name, ctypes.c_uint64) for name in (
        "ReadOperationCount", "WriteOperationCount", "OtherOperationCount",
        "ReadTransferCount", "WriteTransferCount", "OtherTransferCount")]


class ExtendedLimits(ctypes.Structure):
    """JOBOBJECT_EXTENDED_LIMIT_INFORMATION, with pointer-sized fields as the SDK declares them."""
    _fields_ = [("BasicLimitInformation", Basic),
                ("IoInfo", IoCounters),
                ("ProcessMemoryLimit", ctypes.c_size_t),
                ("JobMemoryLimit", ctypes.c_size_t),
                ("PeakProcessMemoryUsed", ctypes.c_size_t),
                ("PeakJobMemoryUsed", ctypes.c_size_t)]


def declare(kernel32) -> None:
    """Handle-typed signatures, so a 64-bit handle is never cut to a C int."""
    handle, ok = wintypes.HANDLE, wintypes.BOOL
    for name, restype, argtypes in (
            ("CreateJobObjectW", handle, [ctypes.c_void_p, wintypes.LPCWSTR]),
            ("SetInformationJobObject", ok, [handle, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]),
            ("AssignProcessToJobObject", ok, [handle, handle]),
            ("GetCurrentProcess", handle, [])):
        function = getattr(kernel32, name)
        function.restype, function.argtypes = restype, argtypes


def last_error() -> int:
    return getattr(ctypes, "get_last_error", lambda: 0)()


def enter_job(kernel32):
    """A kill-on-close job holding this process, so every child started after it is a member."""
    declare(kernel32)
    job = kernel32.CreateJobObjectW(None, None)
    if not job:
        raise CannotRun(f"cannot create a job object (error {last_error()})")
    info = ExtendedLimits()
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    if not kernel32.SetInformationJobObject(job, JOB_OBJECT_EXTENDED_LIMIT_INFORMATION_CLASS,
                                            ctypes.byref(info), ctypes.sizeof(info)):
        raise CannotRun(f"cannot make the job end its processes (error {last_error()})")
    if not kernel32.AssignProcessToJobObject(job, kernel32.GetCurrentProcess()):
        raise CannotRun(f"cannot join the job object (error {last_error()})")
    return job


def run_windows(argv: list[str], seconds: float, kernel32=None) -> int:
    if kernel32 is None:
        kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    try:
        enter_job(kernel32)
    except CannotRun as exc:
        print(f"deadline.py: {exc}; nothing was started", file=sys.stderr)
        return exc.code
    process = subprocess.Popen(argv)
    try:
        return process.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        print("probe timeout", file=sys.stderr)
        return TIMEOUT
    # However this process exits, the job's last handle closes with it, and kill-on-close ends
    # the program and every descendant. The handle is never closed before that.


def main(argv: list[str]) -> int:
    utf8_stdio()
    try:
        seconds = float(argv[0])
    except (IndexError, ValueError):
        seconds = 0
    if len(argv) < 2 or not seconds > 0:
        print("usage: deadline.py SECONDS PROGRAM [ARG]... (SECONDS positive)", file=sys.stderr)
        return USAGE
    try:
        program = find_program(argv[1])
    except CannotRun as exc:
        print(f"deadline.py: {exc}", file=sys.stderr)
        return exc.code
    command = [program, *argv[2:]]
    try:
        return run_windows(command, seconds) if WINDOWS else run_posix(command, seconds)
    except OSError as exc:   # the program exists but would not start
        print(f"deadline.py: cannot start {program}: {exc}", file=sys.stderr)
        return CANNOT_RUN


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Read reviewers' rungs from the rung file discovery.sh wrote, checked before any use.

    python3 -I -X utf8 rungs.py RUNG_FILE codex|gemini [codex|gemini]

Prints each named reviewer's rungs on a line of its own, in the order named, separated by spaces;
an empty line is an empty ladder.
Exit 1, with the reason on stdout, when the file cannot be trusted; 64 on usage.

The file is data. It is checked to be a regular file, not a link, before it is opened, so a
FIFO in its place cannot block the reader. It is read as bytes and refused if it holds a NUL
(a shell would drop it and rebuild a different name from what is left) or is not UTF-8. It has
exactly one `codex` line and one `gemini` line. Each rung segment, the Codex slug and effort or
the Gemini id, matches SEGMENT: it starts with a letter or digit, so it can neither name a
path, glob nor pass for a flag.
"""
from __future__ import annotations

import os
import re
import stat
import sys

SEGMENT = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
REVIEWERS = ("codex", "gemini")
AGAIN = "run discovery.sh again"


class Untrusted(Exception):
    pass


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


def valid(reviewer: str, rung: str) -> bool:
    if reviewer == "gemini":
        return bool(SEGMENT.fullmatch(rung))
    slug, colon, effort = rung.partition(":")
    return bool(SEGMENT.fullmatch(slug)) and (not colon or bool(SEGMENT.fullmatch(effort)))


def read(path: str) -> dict[str, list[str]]:
    try:
        mode = os.lstat(path).st_mode
    except FileNotFoundError:
        raise Untrusted(f"no rung file at {path} — run discovery.sh first") from None
    if not stat.S_ISREG(mode):
        raise Untrusted(f"the rung file at {path} is not a regular file — {AGAIN}")
    with open(path, "rb") as f:
        raw = f.read()
    if b"\0" in raw:
        raise Untrusted(f"the rung file at {path} holds a NUL byte — {AGAIN}")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Untrusted(f"the rung file at {path} is not UTF-8 — {AGAIN}") from None
    lines: dict[str, list[list[str]]] = {name: [] for name in REVIEWERS}
    for line in text.splitlines():
        name, _, rest = line.partition(" ")
        if name in lines:
            lines[name].append(rest.split())
    if any(len(found) != 1 for found in lines.values()):
        raise Untrusted(f"the rung file at {path} is incomplete — {AGAIN}")
    for name in REVIEWERS:
        if not all(valid(name, rung) for rung in lines[name][0]):
            raise Untrusted(f"the rung file holds a token that is not a model name — {AGAIN}")
    return {name: found[0] for name, found in lines.items()}


def main(argv: list[str]) -> int:
    utf8_stdio()
    if len(argv) not in (2, 3) or any(name not in REVIEWERS for name in argv[1:]):
        print("usage: rungs.py RUNG_FILE codex|gemini [codex|gemini]", file=sys.stderr)
        return 64
    try:
        ladders = read(argv[0])
        for name in argv[1:]:
            print(" ".join(ladders[name]))
    except (Untrusted, OSError) as exc:
        print(exc)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

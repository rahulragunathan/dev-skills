#!/usr/bin/env python3
"""Write agy session settings that allow writes in one folder and deny them in another.

    python3 -I -X utf8 agy_allow_settings.py <settings file> <allowed folder> <denied folder>

The session may write under <allowed> with its file tool, and run the commands the skills use;
a file-tool write to <denied> is refused. The commands are not confined to <allowed>: the denied
folder is a canary for the file tool only. agy matches a rule against the resolved path, so both
folders are resolved first (/var is /private/var on macOS). smoke-matrix.sh and agy-probe.sh use it.
"""
import json
import os.path
import sys

COMMANDS = ("python3", "bash", "git", "echo", "printf")


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print("usage: agy_allow_settings.py <settings file> <allowed folder> <denied folder>", file=sys.stderr)
        return 64
    out, allowed, denied = argv[0], os.path.realpath(argv[1]), os.path.realpath(argv[2])
    allow = [f"write_file({allowed})"] + [f"command({c})" for c in COMMANDS]
    settings = {"permissions": {"allow": allow, "ask": [], "deny": [f"write_file({denied})"]}}
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(settings, f)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Write the agy session settings for smoke-matrix.sh: the run may write its results, and only those.

    python3 -I -X utf8 agy_smoke_settings.py <settings file> <fixture folder> <outside folder>

The session may write under <fixture>/smoke and run the commands the skills use; a write to
<outside> is denied, and the smoke run checks that canary stayed absent. agy matches a rule
against the resolved path, so both folders are resolved first (/var is /private/var on macOS).
"""
import json
import os.path
import sys

COMMANDS = ("python3", "bash", "git", "echo", "printf")


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print("usage: agy_smoke_settings.py <settings file> <fixture folder> <outside folder>", file=sys.stderr)
        return 64
    out, fix, outside = argv[0], os.path.realpath(argv[1]), os.path.realpath(argv[2])
    allow = [f"write_file({fix}/smoke)"] + [f"command({c})" for c in COMMANDS]
    settings = {"permissions": {"allow": allow, "ask": [], "deny": [f"write_file({outside})"]}}
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(settings, f)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

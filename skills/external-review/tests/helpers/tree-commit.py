#!/usr/bin/env python3
"""Point HEAD at a new commit whose tree holds exactly the given paths, each file holding its path.

    python3 -I -X utf8 tree-commit.py PATH...

Run inside a repository. The trees are written with git mktree, never through the index, so a
name Git for Windows refuses to stage (CON, a backslash, a trailing dot) still reaches HEAD. The
index and the working tree are left alone, so only tools that read HEAD's tree see the commit.
"""
from __future__ import annotations

import subprocess
import sys


def git(*args: str, data: bytes | None = None) -> str:
    return subprocess.run(["git", *args], input=data, capture_output=True,
                          check=True).stdout.decode().strip()


def write_tree(entries: dict) -> str:
    """entries maps a name to a file's content (bytes) or to a subtree (dict)."""
    lines = []
    for name, value in sorted(entries.items()):
        if isinstance(value, dict):
            lines.append(f"040000 tree {write_tree(value)}\t{name}")
        else:
            lines.append(f"100644 blob {git('hash-object', '-w', '--stdin', data=value)}\t{name}")
    return git("mktree", "-z", data="".join(line + "\0" for line in lines).encode("utf-8"))


def main(paths: list[str]) -> int:
    root: dict = {}
    for path in paths:
        *folders, leaf = path.split("/")
        node = root
        for folder in folders:
            node = node.setdefault(folder, {})
        node[leaf] = (path + "\n").encode("utf-8")
    commit = git("commit-tree", write_tree(root), "-p", "HEAD", "-m", "fixture")
    git("update-ref", "HEAD", commit)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

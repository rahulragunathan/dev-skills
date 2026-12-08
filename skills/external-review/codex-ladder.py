#!/usr/bin/env python3
"""Rank the Codex models in Codex's model cache, best reviewer first.

Prints up to three distinct `slug:effort` rungs, space-separated. Exits 1 when
the cache is missing, not UTF-8, not JSON or has no list of models, with one
stderr line naming the error's class; the caller treats that as "no Codex
reviewer". A malformed entry is skipped.

Only models the cache lists as visible are offered. The STRONGEST family
(Astra) is left out unless --strongest is given: it runs only when the user asks
for it, since its usage runs out. The rest rank by family, by FAMILIES, with an unlisted family after every listed one; then newest version
first (the number after `gpt`; anything else ranks last); then by slug. The
model comes first, then its effort. The cache's own `priority` is not used: it is OpenAI's
default pick, not a capability rank. Every rung runs at `high`, the user's
default; a model without it is skipped. Another effort is used only when the
user asks for it, with --effort: medium, xhigh or max.

Usage:
    codex-ladder.py [CACHE] [--effort medium|high|xhigh|max] [--strongest]
        (defaults: ~/.codex/models_cache.json, high)
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys

# The user's ranking of OpenAI families, strongest first.
FAMILIES = ("astra", "sol", "terra", "luna")
# Offered only with --strongest, when the user asks for it: the default reviewer is Sol.
STRONGEST = "astra"
# The effort every rung runs at: `high`, the user's default. Another runs only
# when the user asks for it (--effort). `ultra` is never one: it delegates the
# work to other models.
DEFAULT_EFFORT = "high"
EFFORTS = ("medium", "high", "xhigh", "max")
VERSION = re.compile(r"\d+(?:\.\d+)*")
SLUG = re.compile(r"[a-z0-9][a-z0-9.-]*")


def version_key(version: str) -> tuple[int, ...]:
    """Newest first, with 4 read as 4.0.0 so that 4.1 sorts above it."""
    parts = [int(n) for n in version.split(".")]
    return tuple(-n for n in parts + [0] * (4 - len(parts)))


def rank(slug: str) -> tuple:
    words = slug.split("-")
    # The version is the word after `gpt` (gpt-6.2-sol); in o3-2025-04-16 the
    # numbers are a date, and such a model ranks after every versioned one.
    version = words[1] if words[0] == "gpt" and len(words) > 1 and VERSION.fullmatch(words[1]) else None
    family = next((FAMILIES.index(w) for w in words if w in FAMILIES), len(FAMILIES))
    return (
        family,
        (0, version_key(version)) if version else (1, ()),
        slug,
    )


def usable(m) -> bool:
    """A listed model entry with a well-formed slug; anything else is skipped, not fatal."""
    return (isinstance(m, dict) and m.get("visibility") == "list"
            and isinstance(m.get("slug"), str) and SLUG.fullmatch(m["slug"]) is not None)


def ladder(models: list, effort: str = DEFAULT_EFFORT, strongest: bool = False) -> list[str]:
    # A slug listed more than once offers every effort any of its entries does.
    supported: dict[str, set] = {}
    for m in filter(usable, models):
        levels = m.get("supported_reasoning_levels")
        efforts = ({e["effort"] for e in levels if isinstance(e, dict) and isinstance(e.get("effort"), str)}
                   if isinstance(levels, list) else set())
        supported.setdefault(m["slug"], set()).update(efforts)
    rungs = []
    for slug, efforts in supported.items():
        if not strongest and STRONGEST in slug.split("-"):
            continue
        # A model that cannot run at the effort is skipped, not run at another.
        if effort in efforts:
            rungs.append((rank(slug), f"{slug}:{effort}"))
    return [rung for _, rung in sorted(rungs)][:3]


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


def main() -> int:
    utf8_stdio()
    ap = argparse.ArgumentParser()
    ap.add_argument("cache", nargs="?", default="~/.codex/models_cache.json")
    ap.add_argument("--effort", choices=EFFORTS, default=DEFAULT_EFFORT,
                    help="only when the user asks for an effort other than high")
    ap.add_argument("--strongest", action="store_true",
                    help=f"also offer {STRONGEST}, first; only when the user asks for it")
    args = ap.parse_args()
    path = pathlib.Path(args.cache).expanduser()
    try:
        models = json.loads(path.read_text(encoding="utf-8"))["models"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f"codex-ladder.py: cannot read {path}: {type(exc).__name__}", file=sys.stderr)
        return 1
    if not isinstance(models, list):
        print(f"codex-ladder.py: {path} has no list of models", file=sys.stderr)
        return 1
    rungs = ladder(models, args.effort, args.strongest)
    print(" ".join(rungs))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

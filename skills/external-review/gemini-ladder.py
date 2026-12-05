#!/usr/bin/env python3
"""Rank the Gemini models `agy models` lists, best reviewer first.

Reads `agy models` output on stdin and prints up to three model ids, one per
model class, space-separated. Prints an empty line when no model qualifies; the
caller treats that as "no Gemini reviewer", never as an empty loop.

The model class comes first, then the effort: the user's rule. The STRONGEST
family (Carbon) is left out unless --strongest is given: it runs only when the
user asks for it, and the default reviewer is Neon. A class is the
id without its effort suffix (gemini-4-neon for gemini-4-neon-high). Classes
rank, most significant first:
  1. family, by FAMILIES, with an unlisted family (older lines such as flash
     or lite included) after every listed one;
  2. version, newest first;
  3. class name, so the order never depends on how agy printed the list.
Each class is offered once, at `high`, the user's default: its -high id, else
its suffix-less id, which the review loop runs with `--effort high`. A class
with neither is skipped. Orchestrator models, efforts below
medium (low, minimal, none) and ultra, which delegates the work, are never
offered. medium, xhigh or max is used only when the user asks for it (--effort).
"""
from __future__ import annotations

import argparse
import re
import sys

# The user's ranking of Gemini families, strongest first.
# Argon, the first Gemini 4 model, is superseded and ranks with the older lines
# (pro, flash, lite) after every listed family.
FAMILIES = ("carbon", "neon", "hydrogen")
# Offered only with --strongest, when the user asks for it.
STRONGEST = "carbon"
# Within a class, the variant to run for each effort the user can ask for: ""
# is the suffix-less id, which the review loop runs with --effort high.
PREFERENCE = {"high": ("high", ""), "xhigh": ("xhigh",), "max": ("max",), "medium": ("medium",)}
EFFORTS = {"high", "xhigh", "max", "medium", "low", "minimal", "none", "ultra"}
VERSION = re.compile(r"\d+(?:\.\d+)*")
# An id is used unquoted as a shell word list, so it may hold no pattern character.
MODEL_ID = re.compile(r"gemini-[a-z0-9.-]+")


def version_key(version: str) -> tuple[int, ...]:
    """Newest first, with 4 read as 4.0.0 so that 4.1 sorts above it."""
    parts = [int(n) for n in version.split(".")]
    return tuple(-n for n in parts + [0] * (4 - len(parts)))


def split(model: str) -> tuple[str, str]:
    """(class, effort suffix), with "" for an id that carries no effort."""
    head, _, last = model.rpartition("-")
    return (head, last) if last in EFFORTS else (model, "")


def rank(model_class: str) -> tuple:
    words = model_class.split("-")[1:]
    version = words.pop(0) if words and VERSION.fullmatch(words[0]) else None
    family = next((FAMILIES.index(w) for w in words if w in FAMILIES), len(FAMILIES))
    return (
        family,
        (0, version_key(version)) if version else (1, ()),
        model_class,
    )


def ladder(lines, effort: str = "high", strongest: bool = False) -> list[str]:
    ids = {line.split()[0] for line in lines if line.strip()}
    variants: dict[str, dict[str, str]] = {}
    for m in ids:
        if MODEL_ID.fullmatch(m) and "orchestrator" not in m and (strongest or STRONGEST not in m.split("-")):
            model_class, suffix = split(m)
            variants.setdefault(model_class, {})[suffix] = m
    rungs = []
    for model_class in sorted(variants, key=rank):
        pick = next((variants[model_class][e] for e in PREFERENCE[effort] if e in variants[model_class]), None)
        if pick:
            rungs.append(pick)
    return rungs[:3]


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


if __name__ == "__main__":
    utf8_stdio()
    ap = argparse.ArgumentParser()
    ap.add_argument("--effort", choices=sorted(PREFERENCE), default="high",
                    help="only when the user asks for an effort other than high")
    ap.add_argument("--strongest", action="store_true",
                    help=f"also offer {STRONGEST}, first; only when the user asks for it")
    args = ap.parse_args()
    print(" ".join(ladder(sys.stdin, args.effort, args.strongest)))

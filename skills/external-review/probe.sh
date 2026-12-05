#!/usr/bin/env bash
# probe.sh — probe every discovered rung once before committing a review pass.
#
#   bash probe.sh --scratchpad DIR [--root ROOT]
#
# Reads DIR/rungs and calls preflight.sh, beside this script, with one --codex-model per Codex
# rung (slug:effort) and one --gemini-model per Gemini rung. Codex probes in ROOT, the export
# codex-root.sh prepared, never the caller's folder. preflight.sh's own lines are its output.
#
# Exit: preflight.sh's status; 1 when there is nothing to probe, no rung file, or Codex rungs
# without --root; 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: probe.sh --scratchpad DIR [--root ROOT]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DIR="" ROOT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) val "${2-}"; DIR="$2"; shift 2 ;;
    --root) val "${2-}"; ROOT="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] || usage
[ -f "$here/preflight.sh" ] || { echo "refused: preflight.sh is not beside probe.sh in $here"; exit 1; }
# The rung file is data, read once so every check and use sees the same bytes. Each rung is a
# plain model name, starting with a letter or digit, so it can neither glob, name a path nor
# pass for a flag; and each reviewer has exactly one line: a missing line is a broken
# discovery, not an empty ladder.
SNAP="$(cat -- "$DIR/rungs" 2>/dev/null)" || { echo "no rung file at $DIR/rungs — run discovery.sh first"; exit 1; }
[ "$(printf '%s\n' "$SNAP" | grep -Ec '^codex( |$)')" = 1 ] && [ "$(printf '%s\n' "$SNAP" | grep -Ec '^gemini( |$)')" = 1 ] \
  || { echo "the rung file at $DIR/rungs is incomplete — run discovery.sh again"; exit 1; }
case " $(printf '%s\n' "$SNAP" | sed -En 's/^(codex|gemini) //p' | tr '\n' ' ') " in
  *[!A-Za-z0-9._:\ -]*|*" -"*|*" ."*|*" :"*) echo "the rung file holds a token that is not a model name — run discovery.sh again"; exit 1 ;;
esac
set -f   # the rungs are split on spaces, never globbed
CODEX_RUNGS="$(printf '%s\n' "$SNAP" | sed -n 's/^codex //p')"
GEMINI_RUNGS="$(printf '%s\n' "$SNAP" | sed -n 's/^gemini //p')"
PROBE_ARGS=()
for m in $CODEX_RUNGS; do
  slug="${m%%:*}"
  case "$m" in *:*) effort="${m#*:}";; *) effort=high;; esac
  PROBE_ARGS+=(--codex-model "$slug:$effort")
done
for m in $GEMINI_RUNGS; do PROBE_ARGS+=(--gemini-model "$m"); done
[ "${#PROBE_ARGS[@]}" -gt 0 ] || { echo "No discovered models to probe"; exit 1; }
PROBE_ARGS+=(--timeout 120 --scratchpad "$DIR")
if [ -n "$CODEX_RUNGS" ]; then
  [ -n "$ROOT" ] || { echo "no --root — prepare the review root with codex-root.sh first"; exit 1; }
  PROBE_ARGS+=(--root "$ROOT")
fi
exec bash "$here/preflight.sh" "${PROBE_ARGS[@]}"

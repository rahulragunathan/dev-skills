#!/usr/bin/env bash
# probe.sh — probe every discovered rung once before committing a review pass.
#
#   bash probe.sh --scratchpad DIR [--root ROOT]
#
# Reads DIR/rungs through rungs.py and calls preflight.sh, both beside this script, with one
# --codex-model per Codex rung (slug:effort) and one --gemini-model per Gemini rung. Codex probes in ROOT, the export
# codex-root.sh prepared, never the caller's folder. preflight.sh's own lines are its output.
#
# Exit: preflight.sh's status; 1 when there is nothing to probe, no rung file, or Codex rungs
# without --root; 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# A native program reads a Windows path; Git Bash's own paths mean nothing to it.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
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
# The rung file is data: rungs.py checks it, a regular file with one line per reviewer and plain
# model names, before anything here uses it.
LADDERS="$(MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$here/rungs.py")" "$(native "$DIR/rungs")" codex gemini)" \
  || { echo "${LADDERS:-cannot read the rung file at $DIR/rungs}"; exit 1; }
{ IFS= read -r CODEX_RUNGS; IFS= read -r GEMINI_RUNGS; } <<< "$LADDERS"
set -f   # the rungs are split on spaces, never globbed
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

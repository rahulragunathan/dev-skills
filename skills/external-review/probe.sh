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
DIR="" ROOT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) DIR="${2:-}"; shift 2 || usage ;;
    --root) ROOT="${2:-}"; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] || usage
[ -f "$DIR/rungs" ] || { echo "no rung file at $DIR/rungs — run discovery.sh first"; exit 1; }
[ -f "$here/preflight.sh" ] || { echo "refused: preflight.sh is not beside probe.sh in $here"; exit 1; }
CODEX_RUNGS="$(sed -n 's/^codex //p' "$DIR/rungs")"
GEMINI_RUNGS="$(sed -n 's/^gemini //p' "$DIR/rungs")"
PROBE_ARGS=()
for m in $CODEX_RUNGS; do
  slug="${m%%:*}"
  case "$m" in *:*) effort="${m#*:}";; *) effort=high;; esac
  PROBE_ARGS+=(--codex-model "$slug:$effort")
done
for m in $GEMINI_RUNGS; do PROBE_ARGS+=(--gemini-model "$m"); done
[ "${#PROBE_ARGS[@]}" -gt 0 ] || { echo "No discovered models to probe"; exit 1; }
PROBE_ARGS+=(--timeout 120)
if [ -n "$CODEX_RUNGS" ]; then
  [ -n "$ROOT" ] || { echo "no --root — prepare the review root with codex-root.sh first"; exit 1; }
  PROBE_ARGS+=(--root "$ROOT")
fi
exec bash "$here/preflight.sh" "${PROBE_ARGS[@]}"

#!/usr/bin/env bash
# discovery.sh — find each reviewer's ladder and write it to a rung file the loops read.
#
#   bash discovery.sh --scratchpad DIR [--effort high|medium|xhigh|max]
#                     [--codex-strongest] [--gemini-strongest] [--codex-cache FILE]
#
# Writes DIR/rungs with two lines, `codex <rung>...` and `gemini <rung>...`; a reviewer with no
# usable rung gets an empty line, and a reason line is printed. codex-ladder.py and
# gemini-ladder.py, beside this script, own the rankings. Nothing is exported: the loops read the
# file, so separate commands see the same ladders.
#
# Exit 0 when the file was written (even with an empty ladder: the reason line says which);
# 1 when the scratchpad cannot be written; 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: discovery.sh --scratchpad DIR [--effort LEVEL] [--codex-strongest] [--gemini-strongest] [--codex-cache FILE]" >&2; exit 64; }
DIR="" EFFORT=high CODEX_STRONGEST="" GEMINI_STRONGEST="" CACHE="$HOME/.codex/models_cache.json"
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) DIR="${2:-}"; [ -n "$DIR" ] || usage; shift 2 || usage ;;
    --effort) EFFORT="${2:-}"; [ -n "$EFFORT" ] || usage; shift 2 || usage ;;
    --codex-strongest) CODEX_STRONGEST=--strongest; shift ;;
    --gemini-strongest) GEMINI_STRONGEST=--strongest; shift ;;
    --codex-cache) CACHE="${2:-}"; [ -n "$CACHE" ] || usage; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] || usage
rm -f -- "$DIR/rungs"   # a discovery that stops early must not leave an earlier run's rungs
for f in codex-ladder.py gemini-ladder.py; do
  [ -f "$here/$f" ] || { echo "refused: $f is not beside discovery.sh in $here"; exit 1; }
done
mkdir -p -- "$DIR" || { echo "refused: cannot create $DIR"; exit 1; }

codex="$(python3 -I "$here/codex-ladder.py" "$CACHE" --effort "$EFFORT" $CODEX_STRONGEST 2>/dev/null)" || codex=""
IFS=: read -r slug effort <<< "${codex%% *}"
if [ -z "$slug" ] || [ -z "$effort" ]; then
  codex=""
  echo "No Codex rung at $EFFORT (no model offers it, or no readable cache) — record no output for Codex, do not run"
fi

gemini=""
if models="$(agy models 2>"$DIR/agy-models.err")"; then
  if gemini="$(printf '%s\n' "$models" | python3 -I "$here/gemini-ladder.py" --effort "$EFFORT" $GEMINI_STRONGEST)"; then
    [ -n "$gemini" ] || echo "No Gemini model offers $EFFORT effort — record no output for Gemini, do not run"
  else
    gemini=""; echo "gemini-ladder.py failed — record no output for Gemini, do not run"
  fi
else
  echo "agy models failed — record no output for Gemini, do not run; agy-models.err says why"
fi

printf 'codex %s\ngemini %s\n' "$codex" "$gemini" > "$DIR/rungs" \
  || { echo "refused: cannot write $DIR/rungs"; exit 1; }
echo "rungs: codex [$codex] gemini [$gemini] -> $DIR/rungs"

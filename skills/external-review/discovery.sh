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
# 1 when the scratchpad is not private or cannot be written; 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: discovery.sh --scratchpad DIR [--effort LEVEL] [--codex-strongest] [--gemini-strongest] [--codex-cache FILE]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DIR="" EFFORT=high CODEX_STRONGEST="" GEMINI_STRONGEST="" CACHE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) val "${2-}"; DIR="$2"; shift 2 ;;
    --effort) val "${2-}"; EFFORT="$2"; shift 2 ;;
    --codex-strongest) CODEX_STRONGEST=--strongest; shift ;;
    --gemini-strongest) GEMINI_STRONGEST=--strongest; shift ;;
    --codex-cache) val "${2-}"; CACHE="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] || usage
case "$EFFORT" in high|medium|xhigh|max) ;; *) usage ;; esac
[ -n "$CACHE" ] || CACHE="${HOME:-}/.codex/models_cache.json"
# On Windows the interpreter on PATH may be the Microsoft Store stub, which opens the Store and
# exits 9009: every helper below would fail without a word. Running it is the test; its path is not.
python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null \
  || { echo "refused: no working Python 3.9 or later on PATH (on Windows, not the Microsoft Store stub)"; exit 1; }
# The scratchpad holds review material: a new one is made private, and an existing one is
# checked before anything in it is removed.
[ -f "$here/scratchpad.py" ] || { echo "refused: scratchpad.py is not beside discovery.sh in $here"; exit 1; }
python3 -I -X utf8 "$here/scratchpad.py" ensure "$DIR" || exit 1
rm -f -- "$DIR/rungs" "$DIR/agy-models.err"   # a discovery that stops early must not leave an earlier run's files
for f in codex-ladder.py gemini-ladder.py; do
  [ -f "$here/$f" ] || { echo "refused: $f is not beside discovery.sh in $here"; exit 1; }
done

# Its stderr is shown: it names why the cache could not be read.
codex="$(python3 -I -X utf8 "$here/codex-ladder.py" "$CACHE" --effort "$EFFORT" $CODEX_STRONGEST)" || codex=""
IFS=: read -r slug effort <<< "${codex%% *}"
if [ -z "$slug" ] || [ -z "$effort" ]; then
  codex=""
  echo "No Codex rung at $EFFORT (no model offers it, or no readable cache) — record no output for Codex, do not run"
fi

gemini=""
if models="$(agy models 2>"$DIR/agy-models.err")"; then
  if gemini="$(printf '%s\n' "$models" | python3 -I -X utf8 "$here/gemini-ladder.py" --effort "$EFFORT" $GEMINI_STRONGEST)"; then
    [ -n "$gemini" ] || echo "No Gemini model offers $EFFORT effort — record no output for Gemini, do not run"
  else
    gemini=""; echo "gemini-ladder.py failed — record no output for Gemini, do not run"
  fi
else
  echo "agy models failed — record no output for Gemini, do not run; agy-models.err says why"
fi

# Written whole to a staging file of its own, then renamed onto the exact name, so no reader
# sees a half-written file and no existing link is written through.
[ ! -e "$DIR/rungs" ] || { echo "refused: $DIR/rungs could not be cleared"; exit 1; }
tmp="$(mktemp "$DIR/rungs.XXXXXX")" || { echo "refused: cannot write in $DIR"; exit 1; }
if ! { printf 'codex %s\ngemini %s\n' "$codex" "$gemini" > "$tmp" && mv -f -- "$tmp" "$DIR/rungs" && [ -f "$DIR/rungs" ]; }; then
  rm -f -- "$tmp"; echo "refused: cannot write $DIR/rungs"; exit 1
fi
echo "rungs: codex [$codex] gemini [$gemini] -> $DIR/rungs"

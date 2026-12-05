#!/usr/bin/env bash
# codex-loop.sh — run one Codex review attempt down the ladder discovery.sh wrote.
#
#   bash codex-loop.sh --scratchpad DIR --root ROOT --mode MODE --pass N --chunk C --attempt A
#                      --prompt-file FILE [--timeout S]
#
# Reads the `codex` line of DIR/rungs through rungs.py, beside this script. Runs each rung
# read-only in ROOT, the export codex-root.sh prepared, and writes
# DIR/codex_<MODE>_p<N>_c<C>_a<A>_<slug>_<effort>.{txt,log,start,state}. Each run is bounded by
# deadline.py, beside this script, at S seconds (default 3600), which ends codex and everything it
# started; a run past it is cut-off. An attempt is done only when
# its answer is a findings list or `No findings.`, as the output contract asks. It downshifts
# only when the log's own ERROR line names this rung as unavailable and preflight.sh, beside
# this script, confirms it.
#
# Exit 0 after the loop ran (the .state files say how it ended); 1 when it could not start;
# 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# A native program reads a Windows path; Git Bash's own paths mean nothing to it.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
usage() { echo "usage: codex-loop.sh --scratchpad DIR --root ROOT --mode MODE --pass N --chunk C --attempt A --prompt-file FILE [--timeout S]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DIR="" ROOT="" MODE="" N="" CHUNK="" ATTEMPT="" PROMPT_FILE="" TIMEOUT=3600
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) val "${2-}"; DIR="$2"; shift 2 ;;
    --root) val "${2-}"; ROOT="$2"; shift 2 ;;
    --mode) val "${2-}"; MODE="$2"; shift 2 ;;
    --pass) val "${2-}"; N="$2"; shift 2 ;;
    --chunk) val "${2-}"; CHUNK="$2"; shift 2 ;;
    --attempt) val "${2-}"; ATTEMPT="$2"; shift 2 ;;
    --prompt-file) val "${2-}"; PROMPT_FILE="$2"; shift 2 ;;
    --timeout) val "${2-}"; TIMEOUT="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] && [ -n "$MODE" ] && [ -n "$N" ] && [ -n "$CHUNK" ] && [ -n "$ATTEMPT" ] && [ -n "$PROMPT_FILE" ] || usage
# These go into file names, so they are plain words.
case "$MODE$N$CHUNK$ATTEMPT" in *[!A-Za-z0-9]*) usage ;; esac
case "$TIMEOUT" in *[!0-9]*|0*) usage ;; esac
# Clear this attempt's files before any check that can stop, so none is left from a previous run.
rm -f -- "$DIR"/codex_"${MODE}"_p"${N}"_c"${CHUNK}"_a"${ATTEMPT}"_* \
  || { echo "cannot clear this attempt's files in $DIR — not run"; exit 1; }
# The rung file is data: rungs.py checks it, a regular file with one line per reviewer and plain
# model names, before anything here uses it.
RUNGS="$(MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$here/rungs.py")" "$(native "$DIR/rungs")" codex)" \
  || { echo "${RUNGS:-cannot read the rung file at $DIR/rungs}"; exit 1; }
set -f   # the rungs are split on spaces, never globbed
[ -n "$RUNGS" ] || { echo "no Codex rung — record no output for Codex"; exit 0; }
[ -n "$ROOT" ] || { echo "no --root — prepare the review root with codex-root.sh first"; exit 1; }
# A readable file with some text that is not whitespace.
[ -f "$PROMPT_FILE" ] && [ -r "$PROMPT_FILE" ] && grep -q '[^[:space:]]' -- "$PROMPT_FILE" \
  || { echo "no prompt in $PROMPT_FILE — not run"; exit 1; }
for f in deadline.py preflight.sh; do
  [ -f "$here/$f" ] || { echo "refused: $f is not beside codex-loop.sh in $here"; exit 1; }
done

# The output contract: a numbered findings list, or the single line No findings. Anything else
# answered something other than the review. Markdown around the number (**1., **1.**, ### 1., - 1.)
# is how models write the list, so it counts.
listed() { grep -Eq '^[[:space:]]*([#>*-]+[[:space:]]*)*(No findings\.|[0-9]+[.)][*_]*([[:space:]]|$))' -- "$1"; }

for m in $RUNGS; do
  slug="${m%%:*}"
  case "$m" in *:*) effort="${m#*:}";; *) effort=high;; esac
  OUT="$DIR/codex_${MODE}_p${N}_c${CHUNK}_a${ATTEMPT}_${slug}_${effort}.txt"
  LOG="${OUT%.txt}.log"; STATE="${OUT%.txt}.state"
  START="${OUT%.txt}.start"
  rm -f "$OUT" "$LOG" "$STATE" "$START"   # never inherit a previous attempt's answer
  rc=0
  date +%s > "$START"   # progress.sh dates the attempt from this, not from the log
  # The prompt on stdin: no argument-size limit. deadline.py runs native programs only, so on
  # Windows this is codex.exe, never the npm shim.
  MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$here/deadline.py")" "$TIMEOUT" codex exec \
    -C "$(native "$ROOT")" --sandbox read-only --skip-git-repo-check \
    -m "$slug" -c model_reasoning_effort="$effort" \
    -o "$(native "$OUT")" - > "$LOG" 2>&1 < "$PROMPT_FILE" || rc=$?
  if [ "$rc" = 124 ]; then
    echo cut-off > "$STATE"; rm -f -- "$OUT"
    echo "$slug:$effort: no answer within ${TIMEOUT}s — the pair is Failed; classify per Failure handling"; break
  fi
  if [ "$rc" = 0 ] && [ -s "$OUT" ]; then
    if listed "$OUT"; then echo done > "$STATE"; break; fi   # it answered; keep this rung
    echo failed > "$STATE"
    echo "$slug:$effort answered without a findings list or No findings. — classify per Failure handling"; break
  fi
  # No grep -q at the end: under pipefail, its early exit would fail the pipe on a long log.
  if grep -E '^ERROR:' "$LOG" | grep -F -- "$slug" | grep -iE 'not supported|unknown model|is not available|entitle' >/dev/null; then
    # The log can quote a refusal from the material under review, so a probe of this rung confirms it.
    CONFIRMED=""
    while read -r who model result; do
      if [ "$who" = codex ] && [ "$model" = "$slug:$effort" ]; then CONFIRMED="$result"; fi
    done <<< "$(bash "$here/preflight.sh" --scratchpad "$DIR" --codex-model "$slug:$effort" --root "$ROOT" --timeout 120 2>&1 || true)"
    case "$CONFIRMED" in
      UNAVAILABLE*) echo unavailable > "$STATE"; echo "unavailable: $slug:$effort — trying the next rung"; continue ;;
    esac
    echo failed > "$STATE"
    echo "$slug:$effort failed, and a probe did not confirm it unavailable (${CONFIRMED:-the probe gave no codex row}) — classify per Failure handling"; break
  fi
  echo failed > "$STATE"
  echo "$slug:$effort failed for a reason that is not availability — classify per Failure handling"; break
done
exit 0

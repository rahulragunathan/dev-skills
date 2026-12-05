#!/usr/bin/env bash
# gemini-loop.sh — run one Gemini review attempt down the ladder discovery.sh wrote.
#
#   bash gemini-loop.sh --scratchpad DIR --mode MODE --pass N --chunk C --attempt A [--timeout S]
#
# Reads the `gemini` line of DIR/rungs (through rungs.py) and the prompt
# DIR/gemini_prompt_p<N>_c<C>.txt. The prompt reaches agy on stdin as a stream-json request,
# never as an argument, and every session runs with settings that deny all tools (agy_stream.py,
# beside this script, builds both). Each run is bounded by deadline.py at S seconds (default
# 1560); agy's own print timeout is 60 seconds less (a tenth less for a bound of 120 or under).
#
# Each rung writes DIR/gemini_<MODE>_p<N>_c<C>_a<A>_<model>.{part,err,start,state}: agy's stream
# goes to .part. agy_stream.py's completion rule decides the end, and the answer must also be a
# findings list or `No findings.`. A done run writes the answer to .txt and keeps the stream as
# .stream; any other is set aside as .partial. .state is done, cut-off, failed or unavailable.
# It downshifts only when stderr names an availability error and a probe of that rung
# (preflight.sh) confirms it.
#
# Exit 0 after the loop ran (the .state files say how it ended); 1 when it could not start (no
# rung file, no prompt, a prompt it cannot send, a request over 120000 bytes); 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# A native program reads a Windows path; Git Bash's own paths mean nothing to it.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }

usage() { echo "usage: gemini-loop.sh --scratchpad DIR --mode MODE --pass N --chunk C --attempt A [--timeout S]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DIR="" MODE="" N="" CHUNK="" ATTEMPT="" TIMEOUT=1560
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) val "${2-}"; DIR="$2"; shift 2 ;;
    --mode) val "${2-}"; MODE="$2"; shift 2 ;;
    --pass) val "${2-}"; N="$2"; shift 2 ;;
    --chunk) val "${2-}"; CHUNK="$2"; shift 2 ;;
    --attempt) val "${2-}"; ATTEMPT="$2"; shift 2 ;;
    --timeout) val "${2-}"; TIMEOUT="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] && [ -n "$MODE" ] && [ -n "$N" ] && [ -n "$CHUNK" ] && [ -n "$ATTEMPT" ] || usage
# These go into file names, so they are plain words.
case "$MODE$N$CHUNK$ATTEMPT" in *[!A-Za-z0-9]*) usage ;; esac
case "$TIMEOUT" in *[!0-9]*|0*) usage ;; esac
# Clear this attempt's files before any check that can stop, so none is left from a previous run.
rm -f -- "$DIR"/gemini_"${MODE}"_p"${N}"_c"${CHUNK}"_a"${ATTEMPT}"_* \
  || { echo "cannot clear this attempt's files in $DIR — not run"; exit 1; }
# The rung file is data: rungs.py checks it, a regular file with one line per reviewer and plain
# model names, before anything here uses it.
RUNGS="$(MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$here/rungs.py")" "$(native "$DIR/rungs")" gemini)" \
  || { echo "${RUNGS:-cannot read the rung file at $DIR/rungs}"; exit 1; }
set -f   # the rungs are split on spaces, never globbed
[ -n "$RUNGS" ] || { echo "no Gemini rung — record no output for Gemini"; exit 0; }
# agy starts in the scratchpad, never in the folder the review was run from: it reads a
# workspace's own rules into the session, and the repository's would then steer the review.
DIR="$(cd -- "$DIR" && pwd)" || { echo "cannot enter the scratchpad $DIR — not run"; exit 1; }

for f in agy_stream.py deadline.py preflight.sh; do
  [ -f "$here/$f" ] || { echo "refused: $f is not beside gemini-loop.sh in $here"; exit 1; }
done
stream_py() { MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$here/agy_stream.py")" "$@"; }

PROMPT_FILE="$DIR/gemini_prompt_p${N}_c${CHUNK}.txt"
[ -s "$PROMPT_FILE" ] || { echo "no prompt for this chunk — not run"; exit 1; }
BASE="$DIR/gemini_${MODE}_p${N}_c${CHUNK}_a${ATTEMPT}"
REQUEST="${BASE}_request.json"; SETTINGS="${BASE}_settings.json"
# The request is built once, and its size is the exact count of bytes agy reads.
SIZE="$(stream_py request "$(native "$PROMPT_FILE")" "$(native "$REQUEST")")" \
  || { echo "${SIZE:-cannot build the request} — not run"; exit 1; }
case "$SIZE" in ''|*[!0-9]*) echo "cannot measure the request — not run"; exit 1 ;; esac
[ "$SIZE" -le 120000 ] || { echo "request over 120000 bytes — split the chunk; agy would truncate it"; exit 1; }
stream_py settings "$(native "$SETTINGS")" || { echo "cannot write the deny-all settings — not run"; exit 1; }
# agy returns before the bound: a minute early, or a tenth early for a bound of two minutes or less.
if [ "$TIMEOUT" -gt 120 ]; then PRINT=$((TIMEOUT - 60)); else PRINT=$((TIMEOUT * 9 / 10)); fi
[ "$PRINT" -ge 1 ] || PRINT=1

# The output contract: a numbered findings list, or the single line No findings. Anything else
# answered something other than the review. Markdown around the number (**1., **1.**, ### 1., - 1.)
# is how models write the list, so it counts.
listed() { grep -Eq '^[[:space:]]*([#>*-]+[[:space:]]*)*(No findings\.|[0-9]+[.)][*_]*([[:space:]]|$))' -- "$1"; }

unavailable_phrase() { grep -iE 'not supported|unknown model|is not available|entitle' "$ERR" >/dev/null; }

for m in $RUNGS; do
  OUT="${BASE}_$m.txt"
  PART="${OUT%.txt}.part"; ERR="${OUT%.txt}.err"; STATE="${OUT%.txt}.state"
  rm -f -- "$OUT" "$PART" "${OUT%.txt}.partial" "${OUT%.txt}.stream" "$ERR" "$STATE" "${OUT%.txt}.start"   # never inherit a previous attempt
  # An id with an effort suffix carries its effort; a suffix-less one is told high.
  case "$m" in *-high|*-xhigh|*-max|*-medium) EFFORT_FLAG=() ;; *) EFFORT_FLAG=(--effort high) ;; esac
  rc=0
  date +%s > "${OUT%.txt}.start"   # progress.sh dates the attempt from this, not from stderr
  ( cd -- "$DIR" && MSYS_NO_PATHCONV=1 exec python3 -I -X utf8 "$(native "$here/deadline.py")" "$TIMEOUT" agy \
    --input-format stream-json --output-format stream-json --model "$m" ${EFFORT_FLAG[@]+"${EFFORT_FLAG[@]}"} \
    --settings "$(native "$SETTINGS")" --print-timeout "${PRINT}s" ) < "$REQUEST" > "$PART" 2> "$ERR" || rc=$?
  if [ "$rc" = 124 ]; then
    # The state goes first, so a set-aside answer is never seen without it.
    echo cut-off > "$STATE"; mv "$PART" "${OUT%.txt}.partial"
    echo "$m: no answer within ${TIMEOUT}s — the pair is Failed; classify per Failure handling"; break
  fi
  unavailable=0; unavailable_phrase && unavailable=1
  if [ "$rc" = 0 ] && [ -s "$PART" ]; then
    vrc=0; VERDICT="$(stream_py verdict "$(native "$PART")" "$(native "$ERR")" "$(native "$OUT")")" || vrc=$?
    [ "$vrc" != 0 ] || listed "$OUT" || { vrc=1; VERDICT="no findings list or No findings."; }
    if [ "$vrc" = 0 ]; then mv "$PART" "${OUT%.txt}.stream"; echo done > "$STATE"; break; fi
    rm -f -- "$OUT"   # an incomplete answer is not coverage
    # A stream whose result is ERROR can carry agy's availability error on stderr, as a failed
    # exit does: that goes to the confirming probe below. Anything else ends the ladder here,
    # a tool that ran above all, whose stream is kept as evidence.
    case "$VERDICT" in *"status is 'ERROR'"*) ;; *) unavailable=0 ;; esac
    if [ "$vrc" = 2 ] || [ "$unavailable" = 0 ]; then
      if [ "$vrc" = 2 ]; then echo cut-off > "$STATE"; else echo failed > "$STATE"; fi
      mv "$PART" "${OUT%.txt}.partial"
      echo "$m: incomplete answer (${VERDICT:-no verdict}) — the pair is Failed; classify per Failure handling"; break
    fi
  fi
  if [ "$unavailable" = 1 ]; then
    # stderr can quote a refusal from the material under review, so a probe of this rung confirms it.
    CONFIRMED=""
    while read -r who model result; do
      if [ "$who" = gemini ] && [ "$model" = "$m" ]; then CONFIRMED="$result"; fi
    done <<< "$(bash "$here/preflight.sh" --scratchpad "$DIR" --gemini-model "$m" --timeout 120 2>&1 || true)"
    case "$CONFIRMED" in
      UNAVAILABLE*) rm -f -- "$PART"; echo unavailable > "$STATE"; echo "unavailable: $m — trying the next rung"; continue ;;
    esac
    echo failed > "$STATE"; mv "$PART" "${OUT%.txt}.partial"
    echo "$m failed, and a probe did not confirm it unavailable (${CONFIRMED:-the probe gave no gemini row}) — classify per Failure handling"; break
  fi
  echo failed > "$STATE"
  mv "$PART" "${OUT%.txt}.partial"     # kept, even empty, so the failed attempt stays visible
  echo "$m failed for a reason that is not availability — classify per Failure handling"; break
done
exit 0

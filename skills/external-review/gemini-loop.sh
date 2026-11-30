#!/usr/bin/env bash
# gemini-loop.sh — run one Gemini review attempt down the ladder discovery.sh wrote.
#
#   bash gemini-loop.sh --scratchpad DIR --mode MODE --pass N --chunk C --attempt A
#
# Reads the `gemini` line of DIR/rungs and the prompt DIR/gemini_prompt_p<N>_c<C>.txt. Each rung
# writes DIR/gemini_<MODE>_p<N>_c<C>_a<A>_<model>.{txt,part,err,state,start}: .txt only for a
# finished answer; a cut-off or failed one is set aside as .partial. .state is done, cut-off,
# failed or unavailable. It downshifts only on an availability error.
#
# Exit 0 after the loop ran (the .state files say how it ended); 1 when it could not start
# (no rung file, no prompt, a prompt over 120000 bytes); 64 on usage.

set -uo pipefail

usage() { echo "usage: gemini-loop.sh --scratchpad DIR --mode MODE --pass N --chunk C --attempt A" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DIR="" MODE="" N="" CHUNK="" ATTEMPT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) val "${2-}"; DIR="$2"; shift 2 ;;
    --mode) val "${2-}"; MODE="$2"; shift 2 ;;
    --pass) val "${2-}"; N="$2"; shift 2 ;;
    --chunk) val "${2-}"; CHUNK="$2"; shift 2 ;;
    --attempt) val "${2-}"; ATTEMPT="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] && [ -n "$MODE" ] && [ -n "$N" ] && [ -n "$CHUNK" ] && [ -n "$ATTEMPT" ] || usage
# These go into file names, so they are plain words.
case "$MODE$N$CHUNK$ATTEMPT" in *[!A-Za-z0-9]*) usage ;; esac
# Clear this attempt's files before any check that can stop, so none is left from a previous run.
rm -f -- "$DIR"/gemini_"${MODE}"_p"${N}"_c"${CHUNK}"_a"${ATTEMPT}"_* \
  || { echo "cannot clear this attempt's files in $DIR — not run"; exit 1; }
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
RUNGS="$(printf '%s\n' "$SNAP" | sed -n 's/^gemini //p')"
[ -n "$RUNGS" ] || { echo "no Gemini rung — record no output for Gemini"; exit 0; }

PROMPT="$(cat "$DIR/gemini_prompt_p${N}_c${CHUNK}.txt" 2>/dev/null)" && [ -n "$PROMPT" ] \
  || { echo "no prompt for this chunk — not run"; exit 1; }
# agy cuts a longer prompt short and still exits 0, so measure what is sent, in bytes. wc
# ends the pipeline, so its status is the one checked: a count from a failed wc is not used.
SIZE="$(printf '%s' "$PROMPT" | wc -c)" || SIZE=""
SIZE="${SIZE//[[:space:]]/}"
case "$SIZE" in ''|*[!0-9]*) echo "cannot measure the prompt — not run"; exit 1 ;; esac
[ "$SIZE" -le 120000 ] || { echo "prompt over 120000 bytes — split the chunk; agy would truncate it"; exit 1; }

for m in $RUNGS; do
  OUT="$DIR/gemini_${MODE}_p${N}_c${CHUNK}_a${ATTEMPT}_$m.txt"
  PART="${OUT%.txt}.part"; ERR="${OUT%.txt}.err"; STATE="${OUT%.txt}.state"
  rm -f -- "$OUT" "$PART" "${OUT%.txt}.partial" "$ERR" "$STATE" "${OUT%.txt}.start"   # never inherit a previous attempt
  # An id with an effort suffix carries its effort; a suffix-less one is told high.
  case "$m" in *-high|*-xhigh|*-max|*-medium) EFFORT_FLAG=() ;; *) EFFORT_FLAG=(--effort high) ;; esac
  rc=0
  date +%s > "${OUT%.txt}.start"   # progress.sh dates the attempt from this, not from stderr
  agy -p "$PROMPT" --model "$m" ${EFFORT_FLAG[@]+"${EFFORT_FLAG[@]}"} --print-timeout 25m > "$PART" 2> "$ERR" || rc=$?
  if [ "$rc" = 0 ] && [ -s "$PART" ]; then
    # agy's own cut-off notice, not any line that mentions the print timeout.
    cut=0; grep -q '^\[agy\] print timeout after .*returning partial output' "$ERR" || cut=$?   # 0 cut off, 1 finished, 2 unreadable
    if [ "$cut" = 1 ]; then mv "$PART" "$OUT"; echo done > "$STATE"; break; fi
    # The state goes first, so the set-aside answer is never seen without it.
    if [ "$cut" = 0 ]; then echo cut-off > "$STATE"; else echo failed > "$STATE"; fi
    mv "$PART" "${OUT%.txt}.partial"   # a cut-off answer is not coverage
    echo "$m: incomplete answer (print timeout or unreadable stderr) — the pair is Failed; classify per Failure handling"; break
  fi
  if grep -qiE 'not supported|unknown model|is not available|entitle' "$ERR"; then
    rm -f "$PART"; echo unavailable > "$STATE"
    echo "unavailable: $m — trying the next rung"; continue
  fi
  echo failed > "$STATE"
  mv "$PART" "${OUT%.txt}.partial"     # kept, even empty, so the failed attempt stays visible
  echo "$m failed for a reason that is not availability — classify per Failure handling"; break
done
exit 0

#!/usr/bin/env bash
# codex-loop.sh — run one Codex review attempt down the ladder discovery.sh wrote.
#
#   bash codex-loop.sh --scratchpad DIR --root ROOT --mode MODE --pass N --chunk C --attempt A
#                      --prompt-file FILE
#
# Reads the `codex` line of DIR/rungs. Runs each rung read-only in ROOT, the export codex-root.sh
# prepared, and writes DIR/codex_<MODE>_p<N>_c<C>_a<A>_<slug>_<effort>.{txt,log,state}. It
# downshifts only when the log's own ERROR line names this rung as unavailable and preflight.sh,
# beside this script, confirms it.
#
# Exit 0 after the loop ran (the .state files say how it ended); 1 when it could not start;
# 64 on usage.

set -uo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: codex-loop.sh --scratchpad DIR --root ROOT --mode MODE --pass N --chunk C --attempt A --prompt-file FILE" >&2; exit 64; }
DIR="" ROOT="" MODE="" N="" CHUNK="" ATTEMPT="" PROMPT_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --scratchpad) DIR="${2:-}"; shift 2 || usage ;;
    --root) ROOT="${2:-}"; shift 2 || usage ;;
    --mode) MODE="${2:-}"; shift 2 || usage ;;
    --pass) N="${2:-}"; shift 2 || usage ;;
    --chunk) CHUNK="${2:-}"; shift 2 || usage ;;
    --attempt) ATTEMPT="${2:-}"; shift 2 || usage ;;
    --prompt-file) PROMPT_FILE="${2:-}"; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DIR" ] && [ -n "$MODE" ] && [ -n "$N" ] && [ -n "$CHUNK" ] && [ -n "$ATTEMPT" ] && [ -n "$PROMPT_FILE" ] || usage
[ -f "$DIR/rungs" ] || { echo "no rung file at $DIR/rungs — run discovery.sh first"; exit 1; }
RUNGS="$(sed -n 's/^codex //p' "$DIR/rungs")"
[ -n "$RUNGS" ] || { echo "no Codex rung — record no output for Codex"; exit 0; }
[ -n "$ROOT" ] || { echo "no --root — prepare the review root with codex-root.sh first"; exit 1; }
PROMPT="$(cat -- "$PROMPT_FILE" 2>/dev/null)" && [ -n "$PROMPT" ] || { echo "no prompt in $PROMPT_FILE — not run"; exit 1; }
[ -f "$here/preflight.sh" ] || { echo "refused: preflight.sh is not beside codex-loop.sh in $here"; exit 1; }

for m in $RUNGS; do
  slug="${m%%:*}"
  case "$m" in *:*) effort="${m#*:}";; *) effort=high;; esac
  OUT="$DIR/codex_${MODE}_p${N}_c${CHUNK}_a${ATTEMPT}_${slug}_${effort}.txt"
  LOG="${OUT%.txt}.log"; STATE="${OUT%.txt}.state"
  rm -f "$OUT" "$LOG" "$STATE"   # never inherit a previous attempt's answer
  rc=0
  codex exec -C "$ROOT" --sandbox read-only --skip-git-repo-check \
    -m "$slug" -c model_reasoning_effort="$effort" \
    -o "$OUT" "$PROMPT" > "$LOG" 2>&1 < /dev/null || rc=$?
  if [ "$rc" = 0 ] && [ -s "$OUT" ]; then echo done > "$STATE"; break; fi   # it answered; keep this rung
  if grep -E '^ERROR:' "$LOG" | grep -F "$slug" | grep -qiE 'not supported|unknown model|is not available|entitle'; then
    # The log can quote a refusal from the material under review, so a probe of this rung confirms it.
    CONFIRMED=""
    while read -r who model result; do
      if [ "$who" = codex ] && [ "$model" = "$slug:$effort" ]; then CONFIRMED="$result"; fi
    done <<< "$(bash "$here/preflight.sh" --codex-model "$slug:$effort" --root "$ROOT" --timeout 120 2>&1 || true)"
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

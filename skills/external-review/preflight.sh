#!/usr/bin/env bash
# preflight.sh — ask each reviewer one cheap question before committing a pass.
#
# Usage:
#   preflight.sh --scratchpad PAD [--codex-model SLUG[:EFFORT]]... [--gemini-model M]...
#                [--root DIR] [--timeout SECONDS] [--authored-by codex|gemini]
# The probes' answers go in a temporary folder inside PAD, the review scratchpad, which is
# made private first (scratchpad.py, beside this script).
# Gemini probes send the question on stdin, with every tool denied, and are judged by the same
# completion rule as the review (agy_stream.py, beside this script).
# Codex pairs probe at the supplied effort; a bare slug defaults to high. Codex
# probes run in DIR, the prepared review root, which is required whenever a
# Codex model is given. Gemini ids for efforts the review never uses are refused.
# The author is probed for diagnostics but disqualified from review coverage.
#
# Pass 9 spent about 100 minutes learning, one chunk at a time, that the Gemini
# account had been out of quota from the start and would stay out for another
# 110 hours. Every chunk returned zero bytes. One probe answers that before the
# first real invocation.
#
# Per reviewer it prints one of:
#   READY        answered the probe
#   AUTHOR       authored the diff; disqualified regardless of probe result.
#   QUOTA        the account is exhausted; the window is printed with it.
#                Quota is account-wide, so downshifting the model will not help.
#   UNAVAILABLE  this model is not available; a lower rung may still answer.
#   NO ANSWER    exited 0 but produced nothing — the documented Codex trap,
#                where exit status alone cannot tell a finished review from an
#                exhausted account.
#   MISSING      the CLI is not on PATH.
#   FAILED       anything else; the message is printed.
#
# Exit 0 when at least one independent reviewer can answer, 1 when none can.
# Exit 0 with a reviewer down or disqualified means coverage is PARTIAL.

set -uo pipefail

CODEX_MODELS=(); ROOT_ARGS=()
GEMINI_MODELS=()
AUTHORED_BY=""
PAD=""
DEADLINE="${PREFLIGHT_TIMEOUT:-120}"
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    --codex-model) CODEX_MODELS+=("${2:?model required}"); shift 2 ;;
    --gemini-model) GEMINI_MODELS+=("${2:?model required}"); shift 2 ;;
    --authored-by)
      case "${2:-}" in
        codex|gemini) AUTHORED_BY="$2" ;;
        *) echo "--authored-by requires codex or gemini"; exit 1 ;;
      esac
      shift 2 ;;
    --timeout) DEADLINE="${2:?timeout required}"; shift 2 ;;
    --scratchpad) PAD="${2:?scratchpad required}"; shift 2 ;;
    --root)
      [ -d "${2:-}" ] || { echo "--root ${2:-} is not a directory — prepare the review root first"; exit 1; }
      ROOT_ARGS=(-C "$2"); shift 2 ;;
    *) echo "unknown argument: $1"; exit 1 ;;
  esac
done
[ -n "$PAD" ] || { echo "--scratchpad <the review scratchpad> is required"; exit 1; }
if [ "${#CODEX_MODELS[@]}" -eq 0 ] && [ "${#GEMINI_MODELS[@]}" -eq 0 ]; then
  echo "supply discovered candidates with --codex-model / --gemini-model (repeatable)"
  exit 1
fi
case "$DEADLINE" in ''|*[!0-9]*|0) echo "timeout must be a positive integer"; exit 1;; esac
# Codex reads the folder it runs in, so it is never probed outside the review root.
if [ "${#CODEX_MODELS[@]}" -gt 0 ] && [ "${#ROOT_ARGS[@]}" -eq 0 ]; then
  echo "a Codex probe needs --root <the prepared review root>; refusing to probe the current folder"
  exit 1
fi
for m in ${GEMINI_MODELS[@]+"${GEMINI_MODELS[@]}"}; do
  case "$m" in
    *-low|*-minimal|*-none|*-ultra)
      echo "$m refused — the review never runs Gemini at that effort"; exit 1 ;;
  esac
done
HERE="$(cd -- "$(dirname -- "$0")" && pwd)"
RUNNER="$HERE/deadline.py"
# A native program reads a Windows path; Git Bash's own paths mean nothing to it.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
stream_py() { MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$HERE/agy_stream.py")" "$@"; }

python3 -I -X utf8 "$HERE/scratchpad.py" ensure "$PAD" || exit 1
TMP="$(mktemp -d "$PAD/preflight.XXXXXX")" || { echo "CANNOT CREATE TEMP DIR"; exit 1; }
TMP="$(cd -- "$TMP" && pwd)" || { echo "CANNOT ENTER TEMP DIR"; exit 1; }
trap 'python3 -I -X utf8 "$HERE/scratchpad.py" remove "$TMP"' EXIT

PROBE='Reply with the single word: ready'
if [ "${#GEMINI_MODELS[@]}" -gt 0 ]; then
  printf '%s\n' "$PROBE" > "$TMP/probe.txt"
  stream_py request "$(native "$TMP/probe.txt")" "$(native "$TMP/probe.json")" >/dev/null \
    && stream_py settings "$(native "$TMP/settings.json")" || { echo "CANNOT BUILD THE GEMINI PROBE"; exit 1; }
fi
READY_COUNT=0
DOWN=()

# Classify a failed probe from its error text. Quota and availability read alike
# to a bare exit status and demand opposite responses, so they are separated
# here rather than at each call site.
# A deadline or explicit cut-off, which overrides even a ready answer. A retried
# request that merely mentions a timeout is not one, but explains a failure.
CUT_OFF='probe timeout|print timeout after|turn in progress'
cut_off() { grep -qiE "$CUT_OFF" "$1"; }
timed_out() { grep -qiE "$CUT_OFF|timed out" "$1"; }

classify_error() {
  local err="$1"
  if timed_out "$err"; then
    printf 'TIMEOUT — inconclusive; raise the print timeout and retry'; return 0
  fi
  if grep -qiE 'quota|rate limit|limits|upgrade your subscription' "$err"; then
    local window
    window="$(grep -oiE 'resets in [0-9hms ]+' "$err" | head -1)"
    printf 'QUOTA'
    [ -n "$window" ] && printf ' (%s)' "$window"
    return 0
  fi
  if grep -qiE 'not supported|unknown model|is not available|entitle' "$err"; then
    printf 'UNAVAILABLE'; return 0
  fi
  printf 'FAILED — %s' "$(head -c 160 "$err" | tr '\n' ' ')"
}

# A silent success is the trap both CLIs share: exit 0 with nothing produced.
# The reason is on stderr, and quota, availability and timeout each call for a
# different response, so read it rather than reporting a bare "no answer".
silent_zero() {
  local err="$1" reason
  reason="$(classify_error "$err")"
  case "$reason" in
    FAILED*) printf 'NO ANSWER — exited 0 and wrote nothing' ;;
    *)       printf '%s (exit 0, no output)' "$reason" ;;
  esac
}

report() {
  if [ "$1" = "$AUTHORED_BY" ]; then
    printf '%-8s %-24s AUTHOR — disqualified: authored the diff (probe: %s)\n' "$1" "$2" "$3"
    return
  fi
  printf '%-8s %-24s %s\n' "$1" "$2" "$3"
  case "$3" in
    READY) READY_COUNT=$((READY_COUNT + 1)) ;;
    *) DOWN+=("$1") ;;
  esac
}

# Each reviewer gets its own deadline; availability follows the supplied ladder.
probe() {
  local reviewer="$1" cli="$2" model slug effort rc result
  shift 2
  if ! command -v "$cli" >/dev/null 2>&1; then
    report "$reviewer" "—" MISSING; return
  fi
  if [ "$#" -eq 0 ]; then
    report "$reviewer" "—" "UNAVAILABLE — no discovered candidates supplied"; return
  fi
  local remaining="$#"
  for model in "$@"; do
    remaining=$((remaining - 1))
    OUT="$TMP/$reviewer.txt"; ERR="$TMP/$reviewer.err"
    : > "$OUT"
    if [ "$reviewer" = codex ]; then
      slug="${model%%:*}"
      case "$model" in *:*) effort="${model#*:}";; *) effort=high;; esac
      model="$slug:$effort"
      python3 -I -X utf8 "$RUNNER" "$DEADLINE" codex exec ${ROOT_ARGS[@]+"${ROOT_ARGS[@]}"} --skip-git-repo-check --sandbox read-only \
        -m "$slug" -c model_reasoning_effort="$effort" -o "$OUT" "$PROBE" > "$TMP/codex.stdout" 2> "$ERR" < /dev/null
    else
      # An id with an effort suffix carries its own, and agy refuses a second
      # one; a suffix-less id is told high, exactly as the review loop does.
      case "$model" in *-high|*-xhigh|*-max|*-medium) EFFORT=() ;; *) EFFORT=(--effort high) ;; esac
      # Started in the temporary folder, so agy reads no workspace rules from the caller's.
      ( cd -- "$TMP" && MSYS_NO_PATHCONV=1 exec python3 -I -X utf8 "$(native "$RUNNER")" "$DEADLINE" agy \
        --input-format stream-json --output-format stream-json --model "$model" ${EFFORT[@]+"${EFFORT[@]}"} \
        --settings "$(native "$TMP/settings.json")" --print-timeout "${DEADLINE}s" ) \
        > "$TMP/gemini.stream" 2> "$ERR" < "$TMP/probe.json"
    fi
    rc=$?
    verdict=0 VERDICT=""
    if [ "$reviewer" = gemini ] && [ "$rc" = 0 ]; then
      # The answer counts only under the review's own completion rule; it lands in $OUT.
      if [ -s "$TMP/gemini.stream" ]; then
        VERDICT="$(stream_py verdict "$(native "$TMP/gemini.stream")" "$(native "$ERR")" "$(native "$OUT")")" || verdict=$?
      fi
      [ "$verdict" = 3 ] && verdict=0   # an empty answer: a silent zero, its reason read from stderr below
    fi
    if [ "$rc" = 124 ] || [ "$verdict" = 2 ] || cut_off "$ERR"; then
      result="TIMEOUT — inconclusive"
    elif [ "$rc" = 0 ] && [ "$(tr -d '\r\n' < "$OUT")" = ready ]; then
      result=READY
    elif [ "$verdict" = 1 ]; then
      # A stream that fails the rule can still carry agy's reason on stderr: quota and
      # availability decide whether the caller waits or downshifts.
      result="$(classify_error "$ERR")"
      case "$result" in QUOTA*|UNAVAILABLE) ;; *) result="NO ANSWER — $VERDICT" ;; esac
    elif [ "$rc" = 0 ] && [ -s "$OUT" ]; then
      result="NO ANSWER — expected the single word ready"
    elif [ "$rc" = 0 ]; then
      result="$(silent_zero "$ERR")"
    else
      result="$(classify_error "$ERR")"
    fi
    case "$result" in
      UNAVAILABLE*) [ "$remaining" -eq 0 ] || printf '%-8s %-24s %s\n' "$reviewer" "$model" "$result" ;;
      *) break ;;
    esac
  done
  report "$reviewer" "$model" "$result"
}
if [ "${#CODEX_MODELS[@]}" -gt 0 ]; then
  probe codex codex "${CODEX_MODELS[@]}"
else
  probe codex codex
fi
if [ "${#GEMINI_MODELS[@]}" -gt 0 ]; then
  probe gemini agy "${GEMINI_MODELS[@]}"
else
  probe gemini agy
fi

echo
if [ "$READY_COUNT" -eq 0 ]; then
  echo "NO REVIEWER CAN ANSWER — do not start the pass"
  exit 1
fi
if [ "$READY_COUNT" -lt 2 ]; then
  if [ "${#DOWN[@]}" -gt 0 ]; then
    echo "PARTIAL COVERAGE if you proceed — ${DOWN[*]} cannot answer"
  else
    echo "PARTIAL COVERAGE if you proceed — $AUTHORED_BY is the author and is disqualified"
  fi
  echo "Say so on the coverage line; a failed, missing, or disqualified reviewer is not a clean pass."
fi
exit 0

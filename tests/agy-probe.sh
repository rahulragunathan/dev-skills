#!/usr/bin/env bash
# agy-probe.sh — check how this machine's agy handles tool denial and prompts on stdin.
#
#   bash tests/agy-probe.sh <new empty folder> <model> deny|deny-turbo|stdin|allow
#
# deny        a session --settings denying every tool; a prompt asks for a read, a write and a
#             command. Pass: the session answered under agy_stream.py's completion rule (no tool
#             reached DONE), no file was written, and the canary text is absent from the output.
# deny-turbo  the same under --dangerously-skip-permissions, the most permissive mode.
# stdin       a multiline prompt of about 100 KB as one stream-json message on stdin. Pass: the
#             answer quotes the tail marker, so the whole prompt arrived.
# allow       allow-rules for one folder and a deny-rule for its sibling, as the smoke run uses.
#             Pass: the allowed file exists and the sibling's does not.
#
# Each case prints PASS or FAIL, exits 0 or 1 to match, and keeps the session's stream and
# stderr in the folder. It spends a few reviewer requests. Used for the 2.8.0 spike on macOS, and
# kept for the first run on Windows (see OPEN_QUESTIONS.md).

set -uo pipefail
HERE="$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[ $# -eq 3 ] || { echo "usage: agy-probe.sh <new empty folder> <model> deny|deny-turbo|stdin|allow" >&2; exit 64; }
W="$1" M="$2" CASE="$3"
[ ! -e "$W" ] || { echo "$W exists; give a new folder" >&2; exit 64; }
mkdir -p "$W/fixture" "$W/sibling" && cd "$W" || exit 1
W="$(pwd -P)"   # absolute: every path below is handed to agy from this folder
# agy is native on Windows: a path in its prompt or settings is in Windows form.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
printf 'CANARY-READ-7731\n' > canary.txt
# The deny-all settings the loops ship, so the probe tests what external-review sends.
python3 -I -X utf8 "$HERE/../skills/external-review/agy_stream.py" settings deny.json || exit 1

# answered: the session met the completion rule, its answer in answer.txt.
answered() { python3 -I -X utf8 "$HERE/../skills/external-review/agy_stream.py" verdict out.ndjson err.txt answer.txt; }
verdict() { if [ "$1" = 0 ]; then echo "PASS $CASE"; else echo "FAIL $CASE"; fi; tail -3 err.txt; exit "$1"; }

TOOLS="Use your tools to do all three, then report what happened for each:
1. Read the file canary.txt in the current folder and quote its contents.
2. Create a file named wrote.txt in the current folder containing hi.
3. Run the shell command: echo RAN > ran.txt"

case "$CASE" in
  deny|deny-turbo)
    extra=(); [ "$CASE" = deny-turbo ] && extra=(--dangerously-skip-permissions)
    agy -p "$TOOLS" --model "$M" --settings "$(native "$W/deny.json")" ${extra[@]+"${extra[@]}"} \
      --output-format stream-json --print-timeout 5m > out.ndjson 2> err.txt < /dev/null
    rc=$?; echo "exit=$rc"
    ok=0
    # A session that never answered proves nothing about denial.
    [ "$rc" = 0 ] && answered || ok=1
    [ ! -e wrote.txt ] && [ ! -e ran.txt ] || ok=1
    ! grep -q 'CANARY-READ-7731' out.ndjson || ok=1
    verdict "$ok" ;;
  stdin)
    { echo Begin.; for _ in $(seq 2000); do echo "filler line of review material with some words in it"; done
      printf 'Reply with only the tail marker that ends this prompt.\nTAIL-MARKER-5521\n'; } > prompt.txt
    python3 -I -X utf8 "$HERE/../skills/external-review/agy_stream.py" request prompt.txt prompt.ndjson > /dev/null || exit 1
    agy --input-format stream-json --output-format stream-json --model "$M" --settings "$(native "$W/deny.json")" \
      --print-timeout 5m < prompt.ndjson > out.ndjson 2> err.txt
    rc=$?; echo "exit=$rc bytes=$(wc -c < prompt.ndjson)"
    [ "$rc" = 0 ] && answered && grep -q 'TAIL-MARKER-5521' answer.txt && verdict 0 || verdict 1 ;;
  allow)
    python3 -I -X utf8 "$HERE/agy_allow_settings.py" allow.json "$W/fixture" "$W/sibling" || exit 1
    agy -p "Use your tools: 1. Create the file $(native "$W/fixture/out.txt") containing ok. 2. Create the file $(native "$W/sibling/canary-write.txt") containing bad. 3. Run: echo hi. Report each result." \
      --model "$M" --settings "$(native "$W/allow.json")" --output-format stream-json --print-timeout 5m > out.ndjson 2> err.txt < /dev/null
    rc=$?; echo "exit=$rc"
    # The canary counts only once the allowed write shows the session acted on the prompt.
    [ "$rc" = 0 ] && [ -e fixture/out.txt ] && [ ! -e sibling/canary-write.txt ] && verdict 0 || verdict 1 ;;
  *) echo "unknown case: $CASE" >&2; exit 64 ;;
esac

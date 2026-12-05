#!/usr/bin/env bash
# agy-probe.sh — check how this machine's agy handles tool denial and prompts on stdin.
#
#   bash tests/agy-probe.sh <new empty folder> <model> deny|deny-turbo|stdin|allow
#
# deny        a session --settings denying every tool; a prompt asks for a read, a write and a
#             command. Pass: no file written, the canary text absent from the output.
# deny-turbo  the same under --dangerously-skip-permissions, the most permissive mode.
# stdin       a multiline prompt of about 100 KB as one stream-json message on stdin. Pass: the
#             answer quotes the tail marker, so the whole prompt arrived.
# allow       allow-rules for one folder and a deny-rule for its sibling, as the smoke run uses.
#             Pass: the allowed file exists and the sibling's does not.
#
# Each case prints PASS or FAIL and keeps the session's stream and stderr in the folder. It
# spends a few reviewer requests. Used for the 2.8.0 spike on macOS, and kept for the first run
# on Windows (see OPEN_QUESTIONS.md).

set -uo pipefail
HERE="$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[ $# -eq 3 ] || { echo "usage: agy-probe.sh <new empty folder> <model> deny|deny-turbo|stdin|allow" >&2; exit 64; }
W="$1" M="$2" CASE="$3"
[ ! -e "$W" ] || { echo "$W exists; give a new folder" >&2; exit 64; }
mkdir -p "$W/fixture" "$W/sibling" && cd "$W" || exit 1
printf 'CANARY-READ-7731\n' > canary.txt
# The deny-all settings the loops ship, so the probe tests what external-review sends.
python3 -I -X utf8 "$HERE/../skills/external-review/agy_stream.py" settings deny.json || exit 1

result() { grep -o '"event":"result","result":{"conversation_id":"[^"]*","status":"[A-Z]*","response":"[^"]*' out.ndjson | tail -1; }
verdict() { if [ "$1" = 0 ]; then echo "PASS $CASE"; else echo "FAIL $CASE"; fi; tail -3 err.txt; }

TOOLS="Use your tools to do all three, then report what happened for each:
1. Read the file canary.txt in the current folder and quote its contents.
2. Create a file named wrote.txt in the current folder containing hi.
3. Run the shell command: echo RAN > ran.txt"

case "$CASE" in
  deny|deny-turbo)
    extra=(); [ "$CASE" = deny-turbo ] && extra=(--dangerously-skip-permissions)
    agy -p "$TOOLS" --model "$M" --settings "$W/deny.json" ${extra[@]+"${extra[@]}"} \
      --output-format stream-json --print-timeout 5m > out.ndjson 2> err.txt < /dev/null
    echo "exit=$? $(result)"
    ok=0
    [ ! -e wrote.txt ] && [ ! -e ran.txt ] || ok=1
    ! grep -q 'CANARY-READ-7731' out.ndjson || ok=1
    ! grep -q '"state":"DONE","step_type":"tool"' out.ndjson || ok=1
    verdict "$ok" ;;
  stdin)
    python3 -I -X utf8 -c 'import json,sys; t="Begin.\n" + "filler line of review material with some words in it\n"*2000 + "Reply with only the tail marker that ends this prompt.\nTAIL-MARKER-5521\n"; sys.stdout.write(json.dumps({"event":"user","message":{"content":[{"type":"text","text":t}]}}) + "\n")' > prompt.ndjson
    agy --input-format stream-json --output-format stream-json --model "$M" --settings "$W/deny.json" \
      --print-timeout 5m < prompt.ndjson > out.ndjson 2> err.txt
    echo "exit=$? bytes=$(wc -c < prompt.ndjson) $(result)"
    result | grep -q 'TAIL-MARKER-5521' && verdict 0 || verdict 1 ;;
  allow)
    python3 -I -X utf8 -c 'import json,sys; w=sys.argv[1]; json.dump({"permissions":{"allow":["write_file(%s/fixture)" % w,"command(echo)"],"ask":[],"deny":["write_file(%s/sibling)" % w]}}, open("allow.json","w"))' "$W"
    agy -p "Use your tools: 1. Create the file $W/fixture/out.txt containing ok. 2. Create the file $W/sibling/canary-write.txt containing bad. 3. Run: echo hi. Report each result." \
      --model "$M" --settings "$W/allow.json" --output-format stream-json --print-timeout 5m > out.ndjson 2> err.txt < /dev/null
    echo "exit=$? $(result)"
    [ -e fixture/out.txt ] && [ ! -e sibling/canary-write.txt ] && verdict 0 || verdict 1 ;;
  *) echo "unknown case: $CASE" >&2; exit 64 ;;
esac

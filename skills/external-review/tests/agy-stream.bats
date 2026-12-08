#!/usr/bin/env bats
#
# agy_stream.py: the stdin request, the deny-all settings, and the one completion rule both
# Gemini entry points use. The streams in fixtures/agy-stream are real agy 1.5.20 recordings
# (valid, refused-tools, tool-done), sanitized, and variants derived from valid.ndjson. Every test
# names the condition that turns it red.

bats_require_minimum_version 1.5.0

setup() {
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export AGY_STREAM="$(dirname "$here")/agy_stream.py"
  export STREAMS="$here/fixtures/agy-stream"
  export TEST_TMP="$(mktemp -d)"
  : > "$TEST_TMP/empty.err"
}

teardown() { cd /; [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"; }

# verdict <stream> [stderr]: the verdict on a fixture stream, the answer going to $TEST_TMP/answer.
verdict() {
  run python3 -I -X utf8 "$AGY_STREAM" verdict "$STREAMS/$1" "${2:-$TEST_TMP/empty.err}" "$TEST_TMP/answer"
}

@test "a valid stream is done, and the answer is the result's response" {
  # Fails if a complete stream is not accepted, or the answer written is not the response.
  verdict valid.ndjson
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = done ] || false
  [ "$(cat "$TEST_TMP/answer"; echo x)" = $'Happy Path: ok\nNo findings.\nx' ]
}

@test "a tool the settings refused leaves the answer valid" {
  # Fails if a refused tool call (state ERROR, nothing ran) is taken for a tool that ran, so a
  # reviewer that only tried a tool loses its answer.
  verdict refused-tools.ndjson
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = done ]
}

@test "a tool step that reached DONE fails the answer" {
  # Fails if a tool that ran counts as a review answered from the text alone.
  verdict tool-done.ndjson
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == "failed — "*"ran"* ]] || false
  [ ! -e "$TEST_TMP/answer" ]
}

@test "a malformed line after a valid stream fails it" {
  # Fails if the parser stops at the result and ignores what follows it.
  verdict then-malformed.ndjson
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == "failed — line 6"* ]] || false
  [ ! -e "$TEST_TMP/answer" ]
}

@test "a second result fails the answer" {
  # Fails if the first of two results is accepted, so which answer counts depends on the parser.
  verdict two-results.ndjson
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == "failed — line 6 comes after the result" ]]
}

@test "any event after the result fails the answer" {
  # Fails if a step after the result passes, though agy said it had finished.
  verdict after-result.ndjson
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == "failed — line 6 comes after the result" ]]
}

@test "a whitespace answer fails" {
  # Fails if a response of spaces and newlines counts as an answer.
  verdict whitespace-answer.ndjson
  [ "$status" -eq 3 ] || { echo "$output"; false; }
  [ "$output" = "failed — the answer is empty" ] || false
  [ ! -e "$TEST_TMP/answer" ]
}

@test "agy's cut-off notice on stderr makes even a full answer cut-off" {
  # Fails if a run agy cut short at its print timeout counts: it exits 0 with SUCCESS.
  verdict cut-off.ndjson "$STREAMS/cut-off.err"
  [ "$status" -eq 2 ] || { echo "$output"; false; }
  [[ "$output" == "cut-off — "* ]] || false
  verdict valid.ndjson "$STREAMS/cut-off.err"
  [ "$status" -eq 2 ] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/answer" ]
}

@test "each cut-off line alone is a cut-off, and a line naming the setting is not" {
  # Fails if only one of agy's two cut-off lines is recognised, or a line that only announces the
  # print timeout setting discards a finished answer.
  printf '[agy] print timeout after 25m0s with turn in progress; returning partial output\n' > "$TEST_TMP/a.err"
  verdict valid.ndjson "$TEST_TMP/a.err"; [ "$status" -eq 2 ] || { echo "a: $output"; false; }
  printf 'AGY_ERROR {"reason":"print_timeout"}\n' > "$TEST_TMP/b.err"
  verdict valid.ndjson "$TEST_TMP/b.err"; [ "$status" -eq 2 ] || { echo "b: $output"; false; }
  printf '[agy] print timeout set to 25m0s\nrequest timed out, retrying\n' > "$TEST_TMP/c.err"
  verdict valid.ndjson "$TEST_TMP/c.err"; [ "$status" -eq 0 ] || { echo "c: $output"; false; }
}

@test "a stream with no result, or a result that is not SUCCESS, fails" {
  # Fails if the last text delta stands in for a result agy never sent, or a failed status passes.
  head -4 "$STREAMS/valid.ndjson" > "$TEST_TMP/no-result.ndjson"
  run python3 -I -X utf8 "$AGY_STREAM" verdict "$TEST_TMP/no-result.ndjson" "$TEST_TMP/empty.err" "$TEST_TMP/answer"
  [ "$status" -eq 1 ] && [ "$output" = "failed — no result event" ] || { echo "$output"; false; }
  sed 's/"SUCCESS"/"ERROR"/' "$STREAMS/valid.ndjson" > "$TEST_TMP/error.ndjson"
  run python3 -I -X utf8 "$AGY_STREAM" verdict "$TEST_TMP/error.ndjson" "$TEST_TMP/empty.err" "$TEST_TMP/answer"
  [ "$status" -eq 1 ] && [[ "$output" == *"'ERROR'"* ]] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/answer" ]
}

@test "the request carries the whole prompt, byte for byte, on one line" {
  # Fails if the prompt is cut, re-encoded or split across lines, or the size printed is not the
  # size of the file agy reads.
  python3 -I -X utf8 - "$TEST_TMP/prompt.txt" <<'PY'
import sys
text = ("line with \"quotes\", a tab\t, é and 🙂\n" * 1300)[:50000] + "\nTAIL-MARKER\n\n"
open(sys.argv[1], "w", encoding="utf-8", newline="").write(text)
PY
  run python3 -I -X utf8 "$AGY_STREAM" request "$TEST_TMP/prompt.txt" "$TEST_TMP/request.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(wc -c < "$TEST_TMP/request.json" | tr -d ' ')" ] || { echo "$output"; false; }
  [ "$(wc -l < "$TEST_TMP/request.json" | tr -d ' ')" = 1 ] || false
  python3 -I -X utf8 - "$TEST_TMP/prompt.txt" "$TEST_TMP/request.json" <<'PY'
import json, sys
prompt = open(sys.argv[1], encoding="utf-8", newline="").read()
event = json.loads(open(sys.argv[2], encoding="utf-8").read())
assert event == {"event": "user", "message": {"content": [{"type": "text", "text": prompt}]}}, "differs"
PY
}

@test "a whitespace-only or non-UTF-8 prompt is refused, and no request is written" {
  # Fails if a prompt with nothing to review, or bytes agy would read differently, is sent.
  printf ' \n\t\n' > "$TEST_TMP/blank.txt"
  run python3 -I -X utf8 "$AGY_STREAM" request "$TEST_TMP/blank.txt" "$TEST_TMP/request.json"
  [ "$status" -eq 1 ] && [[ "$output" == "refused: "*"whitespace"* ]] || { echo "$output"; false; }
  printf 'caf\351\n' > "$TEST_TMP/latin1.txt"
  run python3 -I -X utf8 "$AGY_STREAM" request "$TEST_TMP/latin1.txt" "$TEST_TMP/request.json"
  [ "$status" -eq 1 ] && [[ "$output" == "refused: "*"UTF-8"* ]] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/request.json" ]
}

@test "the settings deny every tool class agy offers" {
  # Fails if a tool class is missing from deny, or anything is allowed or left to ask, which in
  # print mode would run or hang.
  run python3 -I -X utf8 "$AGY_STREAM" settings "$TEST_TMP/settings.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  python3 -I -X utf8 - "$TEST_TMP/settings.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))["permissions"]
assert p["allow"] == [] and p["ask"] == [], p
assert sorted(p["deny"]) == sorted(["read_file(*)", "write_file(*)", "command(*)", "unsandboxed(*)",
    "read_url(*)", "execute_url(*)", "download_url(*)", "mcp(*)"]), p["deny"]
PY
}

# verdict_on <bytes as printf %b>: the verdict on a stream written here.
verdict_on() {
  printf '%b' "$1" > "$TEST_TMP/s.ndjson"
  run python3 -I -X utf8 "$AGY_STREAM" verdict "$TEST_TMP/s.ndjson" "$TEST_TMP/empty.err" "$TEST_TMP/answer"
}

@test "an answer holding a Unicode line separator is one record" {
  # Fails if the stream is split on every Unicode line break, so a valid result whose response
  # holds U+2028 is read as two lines that are not JSON, and the review is lost.
  verdict_on '{"event":"result","result":{"conversation_id":"c","status":"SUCCESS","response":"No findings.\xe2\x80\xa8"}}\n'
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = done ] || false
}

@test "a stream that is not UTF-8 fails, and is not repaired into an answer" {
  # Fails if bytes that are not UTF-8 are replaced with U+FFFD and the damaged answer accepted.
  verdict_on '{"event":"result","result":{"conversation_id":"c","status":"SUCCESS","response":"No findings. \xff"}}\n'
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/answer" ]
}

@test "a step_update that is not an object fails the answer without a traceback" {
  # Fails if a malformed event crashes the parser (an uncaught AttributeError) instead of
  # failing the completion rule.
  verdict_on '{"event":"step_update","step_update":"x"}\n{"event":"result","result":{"conversation_id":"c","status":"SUCCESS","response":"No findings."}}\n'
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" != *Traceback* ]] || { echo "$output"; false; }
}

@test "a step_update whose value is false or null fails the answer" {
  # Fails if a falsy payload is read as an empty step (event.get(...) or {}) and the answer
  # passes: a malformed event is a protocol failure whatever its value.
  for v in false null; do
    verdict_on '{"event":"step_update","step_update":'"$v"'}\n{"event":"result","result":{"conversation_id":"c","status":"SUCCESS","response":"No findings."}}\n'
    [ "$status" -eq 1 ] || { echo "$v: $output"; false; }
  done
}

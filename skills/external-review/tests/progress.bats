#!/usr/bin/env bats
#
# progress.sh: the status line posted while a review pass runs.
# Every test names the condition that turns it red.

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  export TEST_TMP="$(mktemp -d)"
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export PROGRESS="$(dirname "$here")/progress.sh"
}

teardown() { rm -rf "$TEST_TMP"; }

# age <file> <minutes>: set a file's modification time that many minutes back. os.utime, since
# BSD date -v exists only on macOS.
age() { python3 -I -c 'import os, sys, time; t = time.time() - int(sys.argv[2]) * 60; os.utime(sys.argv[1], (t, t))' "$1" "$2"; }

# done_state <output file>: the end state the loops write for a finished attempt.
done_state() { echo done > "${1%.*}.state"; }

@test "a finished invocation reports its byte count" {
  # Fails if a non-empty output file is not reported as done with its size.
  printf 'No findings.\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_max.txt"; done_state "$TEST_TMP/codex_phase_p1_c1_a1_m_max.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"codex c1: done, 13 bytes"* ]]
}

@test "a running invocation reports how long it has run and when its log last moved" {
  # Fails if an empty output is not reported as running with its elapsed time and log age.
  : > "$TEST_TMP/codex_phase_p1_c2_a1_m_max.txt"; age "$TEST_TMP/codex_phase_p1_c2_a1_m_max.txt" 12
  : > "$TEST_TMP/codex_phase_p1_c2_a1_m_max.log"; age "$TEST_TMP/codex_phase_p1_c2_a1_m_max.log" 1
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c2: running 12m, log written 1m ago"* ]]
}

@test "a run past the print timeout is flagged" {
  # Fails if an invocation running longer than 30 minutes is reported as ordinary progress.
  : > "$TEST_TMP/gemini_phase_p1_c3_a1_g-high.txt"; age "$TEST_TMP/gemini_phase_p1_c3_a1_g-high.txt" 31
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"gemini c3: running 31m — past its timeout; check it"* ]]
}

@test "only the named pass is reported, and prompts are not invocations" {
  # Fails if another pass's files or the prompt files appear in the status.
  printf 'x\n' > "$TEST_TMP/codex_phase_p2_c1_a1_m_max.txt"
  printf 'x\n' > "$TEST_TMP/codex_prompt_p1_c1.txt"
  printf 'x\n' > "$TEST_TMP/gemini_phase_p1_c1_a1_g-high.txt"; done_state "$TEST_TMP/gemini_phase_p1_c1_a1_g-high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [ "$(printf '%s\n' "$output" | grep -c ':')" -eq 1 ] || false
  [[ "$output" == *"gemini c1: done"* ]]
}

@test "no invocation files is said plainly" {
  # Fails if an empty scratch directory prints nothing, which reads as a hang.
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"no invocations for pass 1"* ]]
}

@test "an answer still being written is running, not done" {
  # Fails if a Gemini answer that agy is still streaming is reported as done.
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.part"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: running"*"bytes so far"* ]]
}

@test "a cut-off answer is reported as failed" {
  # Fails if an answer set aside as .partial vanishes from the report.
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.partial"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: failed"* ]]
}

@test "a streaming answer past the print timeout is flagged" {
  # Fails if a .part run never gets the timeout warning, so a killed run reads as running forever.
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.part"
  : > "$TEST_TMP/gemini_phase_p2_c1_a1_m.err"
  age "$TEST_TMP/gemini_phase_p2_c1_a1_m.err" 40
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: running 40m"*"past its timeout"* ]]
}

# --- KI-66: attempts and end states -----------------------------------------

@test "a late stderr line does not reset a Gemini run's age" {
  # Fails if the run is dated from its stderr file, which a diagnostic can touch at any time.
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.part"
  echo $(( $(date +%s) - 40 * 60 )) > "$TEST_TMP/gemini_phase_p2_c1_a1_m.start"
  echo "a late warning" > "$TEST_TMP/gemini_phase_p2_c1_a1_m.err"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: running 40m"*"past its timeout"* ]]
}

@test "a retried chunk's earlier attempt is superseded, and a sibling chunk still runs" {
  # Fails if attempt 1 of a retried chunk is reported running beside attempt 2.
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.part"
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a2_m.part"
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c2_a1_m.part"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [ "$(printf '%s\n' "$output" | grep -c 'running')" -eq 2 ] || false
  [[ "$output" == *"gemini c1 a1: superseded by a later attempt"* ]] || false
  [[ "$output" == *"gemini c2: running"* ]]
}

@test "a failed run with output reads failed, and a cut-off reads cut off" {
  # Fails if every set-aside answer is called cut off, whatever ended the run.
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.partial"; echo failed > "$TEST_TMP/gemini_phase_p2_c1_a1_m.state"
  printf '1. half' > "$TEST_TMP/gemini_phase_p2_c2_a1_m.partial"; echo cut-off > "$TEST_TMP/gemini_phase_p2_c2_a1_m.state"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$(printf '%s\n' "$output" | grep 'c1:')" == *"failed — 7 bytes set aside"* ]] || false
  [[ "$(printf '%s\n' "$output" | grep 'c1:')" != *"cut off"* ]] || false
  [[ "$(printf '%s\n' "$output" | grep 'c2:')" == *"failed — answer cut off"* ]]
}

@test "an attempt that only left a state file is reported" {
  # Fails if a pass whose rungs were all unavailable reads as "no invocations" (pass 1, Codex 21).
  echo $(date +%s) > "$TEST_TMP/gemini_phase_p2_c1_a1_m.start"
  echo unavailable > "$TEST_TMP/gemini_phase_p2_c1_a1_m.state"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: unavailable"* ]]
}

@test "a set-aside answer with no state is not called a cut-off" {
  # Fails if a .partial whose end state was never written is labelled cut off.
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.partial"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1: failed — 1 bytes set aside, reason not recorded"* ]]
}

@test "a part file without an attempt number is not superseded and raises no error" {
  # Fails if superseded() compares a missing attempt number and prints an integer error.
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_m.part"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" != *"integer"* ]] || false
  [[ "$output" == *"running"* ]]
}

@test "a .part whose state is already final is not reported as running" {
  # Fails if the process stopped after writing its state but before moving .part (pass 2, Codex 17).
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.part"
  echo failed > "$TEST_TMP/gemini_phase_p2_c1_a1_m.state"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" != *"running"* ]] || false
  [[ "$output" == *"gemini c1: failed"* ]]
}

@test "a retried chunk's earlier failed attempt is superseded too" {
  # Fails if only a .part is checked for a later attempt (Gemini c1 1).
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a1_m.partial"; echo failed > "$TEST_TMP/gemini_phase_p2_c1_a1_m.state"
  printf 'x' > "$TEST_TMP/gemini_phase_p2_c1_a2_m.part"
  run bash "$PROGRESS" "$TEST_TMP" 2
  [[ "$output" == *"gemini c1 a1: superseded by a later attempt"* ]]
}

@test "progress reports a failed Codex attempt as failed" {
  # Fails if an empty Codex output whose loop recorded a final state is reported as running (KI-111).
  : > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  printf 'ERROR: usage limit\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.log"
  echo failed > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.state"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: failed"* ]] || { echo "$output"; false; }
  [[ "$output" != *"running"* ]]
}

@test "a superseded empty Codex attempt is not running" {
  # Fails if an empty earlier attempt is reported as running once a later attempt exists.
  : > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  printf 'No findings.\n' > "$TEST_TMP/codex_phase_p1_c1_a2_m_high.txt"; done_state "$TEST_TMP/codex_phase_p1_c1_a2_m_high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1 a1: superseded by a later attempt"* ]] || { echo "$output"; false; }
  [[ "$output" != *"running"* ]]
}

@test "an unavailable rung's state is not reported beside the rung that answered" {
  # Fails if a rung that left only a `.state` is reported once another rung of the chunk answered.
  echo unavailable > "$TEST_TMP/codex_phase_p1_c1_a1_sol_high.state"
  printf 'ok\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"; done_state "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: done, 3 bytes"* ]] || { echo "$output"; false; }
  [[ "$output" != *"unavailable"* ]] || { echo "$output"; false; }
}

@test "an earlier failed attempt's state is superseded by a later attempt" {
  # Fails if a failed attempt that left only a `.state` is reported as failed once a later attempt exists.
  echo failed > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.state"
  printf 'ok\n' > "$TEST_TMP/codex_phase_p1_c1_a2_m_high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1 a1: superseded by a later attempt"* ]] || { echo "$output"; false; }
  [[ "$output" != *"codex c1: failed"* ]] || { echo "$output"; false; }
}

@test "a failed Codex run that wrote some output is reported as failed" {
  # Fails if a non-empty output whose loop recorded `failed` is reported as done.
  printf 'partial\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  echo failed > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.state"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: failed — 8 bytes"* ]] || { echo "$output"; false; }
  [[ "$output" != *"done"* ]] || { echo "$output"; false; }
}

@test "a later attempt's failure is not hidden by an earlier attempt's answer" {
  # Fails if a retry's failed state is suppressed because an earlier attempt left output.
  printf 'prose\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  echo failed > "$TEST_TMP/codex_phase_p1_c1_a2_m_high.state"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: failed"* ]] || { echo "$output"; false; }
}

@test "an unavailable rung with an empty output is not reported beside the rung that answered" {
  # Fails if an unavailable rung that left an empty `.txt` is still reported once another rung of the attempt answered.
  : > "$TEST_TMP/codex_phase_p1_c1_a1_sol_high.txt"
  echo unavailable > "$TEST_TMP/codex_phase_p1_c1_a1_sol_high.state"
  printf 'ok\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"; done_state "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: done, 3 bytes"* ]] || { echo "$output"; false; }
  [[ "$output" != *"unavailable"* ]] || { echo "$output"; false; }
}

# --- the end state is the only proof; portable times; Codex found by its log (W-06, KI-159) ---

@test "an answer with no end state is unfinished, not done" {
  # Fails if a non-empty output counts as done before its loop wrote the done state: Codex writes
  # its -o file before the loop has checked the answer.
  printf 'No findings.\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.txt"
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" != *"done"* ]] || { echo "$output"; false; }
  [[ "$output" == *"codex c1: running"*"no end state yet"* ]] || { echo "$output"; false; }
}

@test "an active Codex run is found by its log" {
  # Fails if a Codex run that has written only its log, as every running one has, is missing
  # from the report.
  echo $(( $(date +%s) - 7 * 60 )) > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.start"
  printf 'thinking\n' > "$TEST_TMP/codex_phase_p1_c1_a1_m_high.log"; age "$TEST_TMP/codex_phase_p1_c1_a1_m_high.log" 2
  run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c1: running 7m, log written 2m ago"* ]] || { echo "$output"; false; }
}

@test "times are read where stat -f succeeds with other output, as on Linux" {
  # Fails if progress.sh tries BSD stat -f %m first: GNU stat -f prints file system details and
  # exits 0, and the arithmetic then fails.
  mkdir "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/stat" <<'SH'
#!/bin/sh
case "$1" in
  -f) printf '  File: "%s"\n    ID: 0 Namelen: 255 Type: apfs\n' "$3"; exit 0 ;;
  -c) exec python3 -I -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$3" ;;
esac
exit 1
SH
  chmod +x "$TEST_TMP/bin/stat"
  : > "$TEST_TMP/codex_phase_p1_c2_a1_m_max.txt"; age "$TEST_TMP/codex_phase_p1_c2_a1_m_max.txt" 12
  PATH="$TEST_TMP/bin:$PATH" run bash "$PROGRESS" "$TEST_TMP" 1
  [[ "$output" == *"codex c2: running 12m"* ]] || { echo "$output"; false; }
}

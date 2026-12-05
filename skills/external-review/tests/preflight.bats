#!/usr/bin/env bats
#
# The reviewer preflight. Every test names the condition that turns it red.
#
# The canary is WASTED: a full run committed against a reviewer that could
# never answer. Pass 9 spent about 100 minutes discovering, one chunk at a
# time, that the Gemini account was out of quota for another 110 hours. The
# probe exists so that costs one call instead of thirteen.

bats_require_minimum_version 1.5.0

# deadline.py runs native programs only, so on Windows each fake also gets a console-script .exe
# (helpers/native-fakes.py) that runs the bash script in $BIN under Git Bash. Built once per file.
setup_file() {
  export NATIVE=""   # never an inherited value: teardown_file removes what it names
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) return 0 ;; esac
  export NATIVE="$(mktemp -d)"
  python3 -I -X utf8 "$BATS_TEST_DIRNAME/helpers/native-fakes.py" "$NATIVE/fakes" agy codex >/dev/null
}

teardown_file() { [ -z "${NATIVE:-}" ] || rm -rf "$NATIVE"; }

# native_path <path>: the path as a native program reads it (cygpath -m on Windows).
native_path() { if [ -n "${NATIVE:-}" ]; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

# install_fake <name>: make $BIN/<name> runnable, as the real CLI would be.
install_fake() {
  chmod +x "$BIN/$1"
  [ -z "${NATIVE:-}" ] || cp "$NATIVE/fakes/bin/$1.exe" "$BIN/$1.exe"
}

# edit_fake <name> <sed script>: edit $BIN/<name> in place. Not with sed -i.bak: it renames the
# original away first, and on Windows the rename onto the now-missing name lands on <name>.exe.
edit_fake() { sed "$2" "$BIN/$1" > "$BIN/$1.new" && cat "$BIN/$1.new" > "$BIN/$1" && rm -f "$BIN/$1.new"; }

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  export TEST_TMP="$(mktemp -d)"
  export BIN="$TEST_TMP/bin"
  mkdir -p "$BIN"
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export PREFLIGHT="$(dirname "$here")/preflight.sh"
  # Replace PATH rather than prepend to it. Prepending leaves the real codex and
  # agy reachable, so a test for a missing CLI reaches the network instead — the
  # fixture then stops carrying the property under test.
  local python_dir; python_dir="$(dirname "$(command -v python3)")"
  export PATH="$BIN:/usr/bin:/bin"
  if [ -n "${NATIVE:-}" ]; then
    # Windows: python3 lives outside /usr/bin, and the native fakes run their script from $BIN.
    PATH="$PATH:$python_dir"
    export FAKE_BIN="$BIN" FAKE_BASH="$(cygpath -w /usr/bin/bash)"
  fi
}

teardown() { cd /; [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"; }

# preflight.sh with this test's scratchpad, which it makes private on first use.
preflight() { bash "$PREFLIGHT" --scratchpad "$TEST_TMP/pad" "$@"; }

# Fake CLIs at the process boundary. Each writes what the real one writes.
fake_codex_ready() {
  cat > "$BIN/codex" <<'EOF'
#!/usr/bin/env bash
out=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && { out="$2"; shift; }; shift; done
[ -n "$out" ] && printf 'ready\n' > "$out"
exit 0
EOF
  install_fake codex
}

fake_codex_silent_zero() {
  # The documented trap: exits 0 and writes no -o file.
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BIN/codex"; install_fake codex
}

# fake_agy <body>: an agy that speaks stream-json, as the real one does with
# --input-format/--output-format stream-json. The body runs as a function given agy's arguments;
# it sees $PROMPT, the prompt the request on stdin carried, and $MODEL. What it prints becomes the
# result's response (a stream it prints passes through), and its return is agy's exit status. A
# failure that prints nothing writes no stream.
fake_agy() {
  {
    # Native: deadline.py runs agy under MSYS_NO_PATHCONV, which the fake inherits, so a Git Bash
    # path handed to python3 inside it would reach Windows Python unconverted.
    printf '#!/usr/bin/env bash\nH=%q\n' "$(native_path "$BATS_TEST_DIRNAME/helpers")"
    printf '%s\n' 'MODEL=""; prev=""; for a; do [ "$prev" = --model ] && MODEL="$a"; prev="$a"; done' \
      'PROMPT="$(python3 -I -X utf8 "$H/agy-fake.py" prompt)"'
    printf 'f() { %s\n}\n' "$1"
    printf '%s\n' 'ANSWER="$(f "$@")"; rc=$?' \
      'if [ -n "$ANSWER" ] || [ "$rc" = 0 ]; then printf "%s\n" "$ANSWER" | python3 -I -X utf8 "$H/agy-fake.py" emit; fi' \
      'exit "$rc"'
  } > "$BIN/agy"
  install_fake agy
}

fake_agy_ready() { fake_agy 'echo ready;'; }

fake_agy_quota() {
  fake_agy 'echo "error: Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 110h19m32s." >&2; return 1;'
}

fake_agy_unavailable() { fake_agy 'echo "error: model is not available for your account" >&2; return 1;'; }

@test "both reviewers ready: reports both and exits 0" {
  fake_codex_ready; fake_agy_ready
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"codex"*"READY"* ]] || { echo "$output"; false; }
  [[ "$output" == *"gemini"*"READY"* ]] || { echo "$output"; false; }
}

@test "an exhausted account is reported as QUOTA, not as a model problem" {
  # THE finding. Quota is account-wide and availability is per model, so the
  # two demand different responses: downshift for one, wait for the other.
  fake_codex_ready; fake_agy_quota
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"QUOTA"* ]] || false
  [[ "$output" != *"gemini"*"UNAVAILABLE"* ]]
}

@test "the quota reset window is surfaced, not swallowed" {
  # Red if the probe reports only pass/fail: the caller needs to know whether
  # to wait an hour or five days before planning the pass.
  fake_codex_ready; fake_agy_quota
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"110h19m32s"* ]]
}

@test "an availability error is UNAVAILABLE, so the caller downshifts instead of waiting" {
  fake_codex_ready; fake_agy_unavailable
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"UNAVAILABLE"* ]] || false
  [[ "$output" != *"gemini"*"QUOTA"* ]]
}

@test "one reviewer ready is exit 0: the pass runs with partial coverage" {
  fake_codex_ready; fake_agy_quota
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 0 ]
  [[ "$output" == *"PARTIAL"* ]]
}

@test "no reviewer able to answer is exit 1" {
  fake_agy_quota
  printf '#!/usr/bin/env bash\necho "error: quota" >&2\nexit 1\n' > "$BIN/codex"; install_fake codex
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 1 ]
}

@test "a missing CLI is MISSING, and is not confused with a failing one" {
  fake_agy_ready
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"codex"*"MISSING"* ]] || false
  [ "$status" -eq 0 ]
}

@test "both CLIs missing is exit 1 and says so" {
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 1 ]
  [[ "$output" == *"codex"*"MISSING"* ]] || false
  [[ "$output" == *"gemini"*"MISSING"* ]]
}

@test "a CLI that exits 0 without producing an answer is not READY" {
  # Codex exits 0 on some quota failures and writes no -o file. Exit status
  # alone cannot tell a finished review from an exhausted account.
  fake_codex_silent_zero; fake_agy_ready
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  # Scoped to the codex line: a bare glob spans newlines, so *"codex"*"READY"*
  # also matches codex on one line and gemini's READY on the next.
  [[ "$(printf '%s\n' "$output" | grep '^codex')" != *"READY"* ]] || false
  [[ "$output" == *"codex"*"NO ANSWER"* ]]
}

@test "a probe timeout is TIMEOUT, not confused with an exhausted account" {
  # Measured live: agy exits 0, writes nothing, and reports a print timeout on
  # stderr. The three silent-zero causes demand different responses — retry,
  # wait for a reset, or downshift — so the probe must say which it saw.
  fake_codex_ready
  fake_agy 'echo "[agy] print timeout after 2m0s with turn in progress; returning partial output" >&2; return 0;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"TIMEOUT"* ]] || false
  [[ "$output" != *"gemini"*"QUOTA"* ]] || false
  [[ "$output" != *"gemini"*"READY"* ]]
}

@test "an exhausted account that exits 0 is still reported as QUOTA" {
  # Red while a silent zero is classified without reading stderr: the reason is
  # there, and 'wait 110 hours' is a different answer from 'retry'.
  fake_codex_ready
  fake_agy 'echo "error: Individual quota reached. Resets in 110h19m32s." >&2; return 0;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"QUOTA"* ]] || false
  [[ "$output" == *"110h19m32s"* ]]
}

@test "preflight requires discovered candidates rather than fixed default models" {
  fake_codex_ready; fake_agy_ready
  run preflight
  [ "$status" -eq 1 ]
  [[ "$output" == *"supply discovered"* ]]
}

@test "nonempty timeout output never reports readiness" {
  fake_codex_ready
  fake_agy 'echo ready; echo "print timeout: turn in progress" >&2;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"TIMEOUT"* ]] || false
  [[ "$output" != *"gemini"*"READY"* ]]
}

@test "unexpected nonempty answer is not the readiness token" {
  fake_codex_ready
  fake_agy 'echo thinking;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$output" == *"gemini"*"NO ANSWER"* ]]
}

@test "codex deadline kills the process group and still probes Gemini" {
  fake_agy_ready
  printf '#!/bin/sh\nsleep 20 &\necho $! > "%s"\nwait\n' "$TEST_TMP/child" > "$BIN/codex"
  install_fake codex
  local started=$SECONDS
  PREFLIGHT_TIMEOUT=1 run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 0 ]
  [ "$((SECONDS - started))" -lt 8 ]
  [[ "$output" == *"codex"*"TIMEOUT"* ]] || false
  [[ "$output" == *"gemini"*"READY"* ]] || false
  ! kill -0 "$(cat "$TEST_TMP/child")" 2>/dev/null
}

@test "unavailable candidate falls through to the next supplied model" {
  fake_agy_ready
  cat > "$BIN/codex" <<'SH'
#!/bin/bash
out=""; model=""
while [ $# -gt 0 ]; do
 case "$1" in -m) model="$2"; shift;; -o) out="$2"; shift;; esac
 shift
done
echo "$model" >> "$TEST_TMP/models"
[ "$model" = unavailable ] && { echo 'model is not available' >&2; exit 1; }
echo ready > "$out"
SH
  install_fake codex
  run preflight --root "$TEST_TMP" --codex-model unavailable --codex-model discovered --gemini-model selected
  [[ "$output" == *"codex"*"discovered"*"READY"* ]] || false
  [ "$(cat "$TEST_TMP/models")" = $'unavailable\ndiscovered' ]
}

@test "one discovered ladder still reports a missing other reviewer" {
  fake_codex_ready
  run preflight --root "$TEST_TMP" --codex-model selected
  [ "$status" -eq 0 ]
  [[ "$output" == *"gemini"*"MISSING"* ]] || false
  [[ "$output" == *"PARTIAL COVERAGE"* ]]
}

@test "QC T2-3: healthy Codex configuration output cannot become a timeout" {
  fake_codex_ready
  edit_fake codex '/exit 0/i\
echo stream_idle_timeout_ms=300000\
echo stream_idle_timeout_ms=300000 >&2\
'
  run preflight --root "$TEST_TMP" --codex-model selected
  [ "$status" -eq 0 ]
  [[ "$output" == *"codex"*"READY"* ]]
}

@test "QC T2-4: the Codex probe carries the real high reasoning effort" {
  fake_codex_ready; fake_agy_ready
  edit_fake codex '2i\
printf "%s\\n" "$@" > "$TEST_TMP/codex-args"\
'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [ "$status" -eq 0 ]
  grep -Fx 'model_reasoning_effort=high' "$TEST_TMP/codex-args"
}

@test "F-09: the documented failure probe uses the same explicit high effort" {
  # Execute the SOP fence; testing preflight.sh cannot cover this separate probe.
  cat > "$BIN/codex" <<'SH'
#!/bin/bash
printf '%s\n' "$@" > "$TEST_TMP/failure-probe-args"
SH
  install_fake codex
  python3 -X utf8 - "$BATS_TEST_DIRNAME/../SKILL.md" "$TEST_TMP/probe.sh" "$TEST_TMP" <<'PY'
import pathlib, re, sys
sys.path.insert(0, str(pathlib.Path(sys.argv[1]).resolve().parents[2] / 'tests')); from fence import fence
code = fence(sys.argv[1], 'failure-probe')
skill_dir = str(pathlib.Path(sys.argv[1]).resolve().parent)
for k, v in (('<slug>', 'selected'), ('<effort>', 'high'), ('<the root codex-root.sh printed>', sys.argv[3]),
             ('${SKILL_DIR:?set SKILL_DIR to the folder holding this SKILL.md}', skill_dir)):
    code = code.replace(k, v)
open(sys.argv[2], 'w', encoding='utf-8', newline='\n').write(code)   # bash reads LF
PY
  run bash "$TEST_TMP/probe.sh"
  [ "$status" -eq 0 ]
  grep -Fx 'model_reasoning_effort=high' "$TEST_TMP/failure-probe-args"
  # Git Bash hands the root to native Python, and so to codex, in Windows form.
  grep -Fx -- "$(native_path "$TEST_TMP")" "$TEST_TMP/failure-probe-args"
}

@test "QC T5 preflight: exhausted availability ladder reports each rung once" {
  fake_agy_unavailable
  run preflight --gemini-model first --gemini-model last
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$output" | grep -c 'last .*UNAVAILABLE')" -eq 1 ]
}

# Fails if a rung's effort is ignored and the probe runs at the hardcoded high.
# preflight.sh receives the ladder's candidates via --codex-model and then runs
# `-c model_reasoning_effort="high"` regardless, so a probe could clear a rung
# at an effort the real review never uses. "QC T2-4" above pins high as the
# default when a bare slug is given; this pins the pair overriding it.
@test "a slug:effort rung probes at that effort, and -m gets the slug alone" {
  fake_codex_ready; fake_agy_ready
  edit_fake codex '2i\
printf "%s\\n" "$@" > "$TEST_TMP/codex-args"\
'
  run preflight --root "$TEST_TMP" --codex-model selected:medium --gemini-model selected
  [ "$status" -eq 0 ]
  grep -Fx 'model_reasoning_effort=medium' "$TEST_TMP/codex-args"
  run grep -Fx 'model_reasoning_effort=high' "$TEST_TMP/codex-args"
  [ "$status" -ne 0 ]
  # -m must carry the slug only; "selected:medium" is not a model id
  grep -Fx 'selected' "$TEST_TMP/codex-args"
  run grep -Fx 'selected:medium' "$TEST_TMP/codex-args"
  [ "$status" -ne 0 ]
}

# ---------------------------------------------------------------------------
# A reviewer that authored the diff is not a reviewer of it.
#
# The skill states this one way only -- "a second opinion from the same model
# is not a second opinion" -- and names Claude. It has to hold for any author:
# when Astra writes the diff, Codex is the author and cannot clear its own work.
# Nothing today expresses that, so a pass with both CLIs ready reads as full
# coverage even when one of them wrote the code under review.
# ---------------------------------------------------------------------------

# Fails if a pass reports full coverage while one of the two answering
# reviewers authored the diff. Full coverage here is the ABSENCE of a partial
# line, so the assertion has to look for the line rather than for its lack.
@test "an authoring reviewer does not count toward coverage" {
  fake_codex_ready; fake_agy_ready          # BOTH answer
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected --authored-by codex
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -q 'PARTIAL COVERAGE'
}

# Fails if excluding the only answering reviewer still reports coverage.
@test "excluding the only answering reviewer leaves no coverage" {
  fake_codex_ready; fake_agy_unavailable
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected --authored-by codex
  [ "$status" -ne 0 ]
  printf '%s\n' "$output" | grep -q 'NO REVIEWER CAN ANSWER'
}

# Fails if an excluded reviewer is reported as unable to answer. It answered
# fine; it is barred. Conflating the two hides why coverage dropped, and the
# operator cannot tell a broken CLI from a disqualified author.
@test "an excluded reviewer is reported as the author, not as unable to answer" {
  fake_codex_ready; fake_agy_ready
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected --authored-by codex
  # Require a completed pass first: without this the assertions below are
  # satisfied by the "unknown argument: --authored-by" rejection, which
  # contains the string "author" and would pass with the flag unimplemented.
  [ "$status" -eq 0 ]
  local msg="$output"
  printf '%s\n' "$msg" | grep -qi 'author'
  [[ "$msg" != *"codex cannot answer"* ]] || false
}

@test "the Gemini probe passes no --effort" {
  # Fails if the probe adds --effort, which agy refuses for any model whose id carries another effort.
  fake_codex_ready; fake_agy_ready
  edit_fake agy '2i\
for a in "$@"; do [ "$a" = --effort ] \&\& { echo "error: --model x conflicts with --effort=high" >\&2; exit 2; }; done\
'
  run preflight --gemini-model gemini-4-neon-xhigh
  [[ "$output" == *"gemini"*"READY"* ]]
}

# probe_setup <codex rungs> <gemini rungs>: probe.sh copied beside a fake preflight.sh that
# records its argument vector (or touches PROBED), with a rung file in $TEST_TMP.
probe_setup() {
  mkdir -p "$TEST_TMP/er"
  cp "$BATS_TEST_DIRNAME/../probe.sh" "$BATS_TEST_DIRNAME/../rungs.py" "$TEST_TMP/er/"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/probe-args"\ntouch "%s/PROBED"\n' "$TEST_TMP" "$TEST_TMP" \
    > "$TEST_TMP/er/preflight.sh"
  printf 'codex %s\ngemini %s\n' "$1" "$2" > "$TEST_TMP/rungs"
}

@test "the documented probe block still probes Codex when the Gemini ladder is empty" {
  # Fails if an empty ladder aborts the probe before the other reviewer is probed.
  probe_setup fixture:high ""
  run bash "$TEST_TMP/er/probe.sh" --scratchpad "$TEST_TMP" --root "$TEST_TMP"
  [ -f "$TEST_TMP/probe-args" ] || false
  grep -Fx 'fixture:high' "$TEST_TMP/probe-args"
}

# discovery_script <codex_ladder body> <gemini_ladder body> [agy models body]: discovery.sh,
# copied beside fake ladders that run the given shell bodies, and a fake agy on PATH. It writes
# $TEST_TMP/discover.sh, which runs discovery.sh at EFFORT and prints both rung lists from the
# rung file it wrote. The fake codex ladder drops the cache path, its first argument.
discovery_script() {
  local er="$TEST_TMP/er"
  mkdir -p "$er"
  cp "$BATS_TEST_DIRNAME/../discovery.sh" "$BATS_TEST_DIRNAME/../scratchpad.py" "$er/"
  fake_ladder() {   # $1 = file, $2 = shell body, $3 = how many leading args to drop
    printf 'import os, subprocess, sys\nbody = %s\nsys.exit(subprocess.run([os.environ.get("FAKE_BASH", "bash"), "-c", body, "ladder", *sys.argv[1 + %s:]]).returncode)\n' \
      "$(printf '%s' "$2" | python3 -I -c 'import json,sys; print(json.dumps(sys.stdin.read()))')" "$3" > "$1"
  }
  fake_ladder "$er/codex-ladder.py" "f() { $1 }; f \"\$@\"" 1
  fake_ladder "$er/gemini-ladder.py" "f() { $2 }; f \"\$@\"" 0
  printf '#!/usr/bin/env bash\n[ "$1" = models ] || exit 2\nf() { %s }\nf\n' "${3:-echo gemini-4-neon-high;}" > "$BIN/agy"
  install_fake agy
  cat > "$TEST_TMP/discover.sh" <<SH
EFFORT=high
bash "$er/discovery.sh" --scratchpad "$TEST_TMP/sp" --effort "\$EFFORT" || exit \$?
c="\$(sed -n 's/^codex //p' "$TEST_TMP/sp/rungs")"; g="\$(sed -n 's/^gemini //p' "$TEST_TMP/sp/rungs")"
echo "codex=[\$c] gemini=[\$g]"
SH
}

@test "a failed Codex discovery still runs Gemini discovery under errexit" {
  # Fails if CODEX_RUNGS="$(codex_ladder)" aborts the block when the ladder exits 1.
  discovery_script 'return 1;' 'echo gemini-4-neon-high;'
  run bash "$TEST_TMP/discover.sh"
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"codex=[] gemini=[gemini-4-neon-high]"* ]]
}

@test "a Gemini listing that fails after printing an id gives an empty ladder" {
  # Fails if a failed agy models still yields rungs, because its status is lost.
  discovery_script 'echo fixture:high;' 'cat;' 'echo gemini-4-neon-high; return 1;'
  run bash "$TEST_TMP/discover.sh"
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"codex=[fixture:high] gemini=[]"* ]]
}

@test "a Codex rung without an effort clears the ladder" {
  # Fails if discovery says "do not run" but leaves CODEX_RUNGS set for the loops.
  discovery_script 'echo fixture;' 'echo gemini-4-neon-high;'
  run bash "$TEST_TMP/discover.sh"
  [[ "$output" == *"codex=[] gemini=[gemini-4-neon-high]"* ]]
}

# Fails if the Gemini loop accepts exit 0 and a non-empty answer when agy reports on stderr that
# it cut the turn short: the partial list then counts as coverage and can satisfy the review
# loop's stop rule.
@test "the documented Gemini loop does not accept a partial answer as coverage" {
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "1. **[High]** a finding cut off mid"; echo "[agy] print timeout after 25m0s with turn in progress; returning partial output" >&2; return 0;' 1 gemini-4-neon-high
  run bash "$TEST_TMP/gemini.sh"
  [[ "$output" == *"incomplete"* ]] || false
  [ ! -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

# gemini_loop <agy body> [chunk] [rungs]: gemini-loop.sh with agy faked on PATH (fake_agy: the
# body sees agy's arguments, $PROMPT and $MODEL), pass 1, writing into $TEST_TMP. The rungs
# default to two.
gemini_loop() {
  printf 'codex \ngemini %s\n' "${3:-gemini-4-neon-high gemini-4-argon-high}" > "$TEST_TMP/rungs"
  fake_agy "$1"
  printf 'bash "%s" --scratchpad "%s" --mode phase --pass 1 --chunk %s --attempt 1\n' \
    "$BATS_TEST_DIRNAME/../gemini-loop.sh" "$TEST_TMP" "${2:-1}" > "$TEST_TMP/gemini.sh"
}

@test "the documented Gemini loop does not run without its chunk's prompt" {
  # Fails if a missing prompt file still invokes agy, filing an answer to nothing under the chunk's name.
  gemini_loop 'touch "$TEST_TMP/AGY-RAN"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/AGY-RAN" ] || false
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the documented Gemini loop keeps a failed run's partial answer out of the output name" {
  # Fails if agy writes part of an answer and exits non-zero, and the output file keeps it.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "1. half a finding"; echo "connection reset" >&2; return 1;'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ] || false
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.partial" ]
}

@test "the documented Gemini loop passes each chunk its own prompt" {
  # Fails if the loop reads a prompt other than this chunk's file.
  printf 'CHUNK-ONE' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  printf 'SHARED' > "$TEST_TMP/gemini_prompt_p1.txt"
  gemini_loop 'printf "%s" "$PROMPT" > "$TEST_TMP/seen"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/seen")" = "CHUNK-ONE" ]
}

@test "the documented Gemini loop keeps a finished answer whose stderr mentions a timeout" {
  # Fails if any "timed out" warning on stderr discards a complete answer.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "No findings."; echo "request timed out, retrying" >&2; return 0;'
  run bash "$TEST_TMP/gemini.sh"
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the documented Gemini loop runs a suffix-less id at high, and a suffixed one as named" {
  # Fails if a suffix-less id runs at agy's default effort, or a suffixed id gets a second effort.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$@" > "$TEST_TMP/args-$MODEL"; echo "No findings.";' 1 gemini-4-neon
  run bash "$TEST_TMP/gemini.sh"
  grep -qx -- '--effort' "$TEST_TMP/args-gemini-4-neon" || false
  grep -qx -- 'high' "$TEST_TMP/args-gemini-4-neon" || false
  gemini_loop 'printf "%s\n" "$@" > "$TEST_TMP/args-$MODEL"; echo "No findings.";' 1 gemini-4-neon-xhigh
  run bash "$TEST_TMP/gemini.sh"
  [ -e "$TEST_TMP/args-gemini-4-neon-xhigh" ] || false   # it ran
  ! grep -qx -- '--effort' "$TEST_TMP/args-gemini-4-neon-xhigh" || false
}

@test "the documented Gemini loop keeps an answer whose stderr only mentions a print timeout setting" {
  # Fails if any "print timeout" text, not agy's own cut-off notice, discards a finished answer.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "No findings."; echo "config: print timeout is 25m" >&2; return 0;'
  run bash "$TEST_TMP/gemini.sh"
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the documented Gemini loop sets aside agy's cut-off answer" {
  # Fails if agy's own print-timeout notice still lets a partial answer count.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "1. half"; echo "[agy] print timeout after 25m0s with turn in progress; returning partial output" >&2; return 0;'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ] || false
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.partial" ]
}

@test "the documented Gemini loop leaves a trace of a failure that wrote nothing" {
  # Fails if a non-availability failure with no output leaves no file progress.sh can report.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "auth expired" >&2; return 1;'
  run bash "$TEST_TMP/gemini.sh"
  [ -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.partial" ]
}

@test "the documented Gemini loop leaves nothing behind for an unavailable rung" {
  # Fails if a rung that downshifted on availability leaves a .partial beside the next rung's answer.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'if [ "$MODEL" = gemini-4-neon-high ]; then echo "x"; echo "model is not supported" >&2; return 1; fi; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.partial" ] || false
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-argon-high.txt" ]
}

@test "the documented Gemini loop reads chunk 2's prompt for chunk 2" {
  # Fails if the prompt file is fixed to one chunk rather than following <chunk>.
  printf 'CHUNK-ONE' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  printf 'CHUNK-TWO' > "$TEST_TMP/gemini_prompt_p1_c2.txt"
  # Only the <chunk> placeholder becomes 2, so a chunk number fixed in the fence stays wrong.
  gemini_loop 'printf "%s" "$PROMPT" > "$TEST_TMP/seen"; echo "No findings.";' 2
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/seen")" = "CHUNK-TWO" ]
}

@test "the Codex probe runs in the review root when one is given" {
  # Fails if preflight probes Codex in the caller's folder instead of the pruned export (KI-61).
  fake_codex_ready; fake_agy_ready
  mkdir -p "$TEST_TMP/root"
  cat > "$BIN/codex" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$TEST_TMP/codex-args"
while [ "$1" != -o ]; do shift; done; echo ready > "$2"
SH
  install_fake codex
  run preflight --codex-model m:high --gemini-model g --root "$TEST_TMP/root"
  grep -qx -- '-C' "$TEST_TMP/codex-args" || false
  grep -qxF -- "$(native_path "$TEST_TMP/root")" "$TEST_TMP/codex-args"
}

@test "the Gemini probe runs a suffix-less id at high, as the review does" {
  # Fails if the probe checks a suffix-less id at agy's default while the review runs it at high (F-132).
  fake_codex_ready; fake_agy_ready
  edit_fake agy '2i\
printf "%s\\n" "$@" > "$TEST_TMP/agy-args"\
'
  run preflight --gemini-model gemini-4-neon
  grep -qx -- '--effort' "$TEST_TMP/agy-args" || false
  grep -qx -- 'high' "$TEST_TMP/agy-args"
}

@test "the documented Gemini loop gives a -max id no second effort" {
  # Fails if -max is not read as an effort suffix, so the loop adds --effort high to it (F-131).
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$@" > "$TEST_TMP/args-$MODEL"; echo "No findings.";' 1 gemini-4-neon-max
  run bash "$TEST_TMP/gemini.sh"
  [ -e "$TEST_TMP/args-gemini-4-neon-max" ] || false
  ! grep -qx -- '--effort' "$TEST_TMP/args-gemini-4-neon-max"
}

@test "discovery passes a requested effort to the real ladders" {
  # Fails if discovery.sh drops --effort on the way to codex-ladder.py or gemini-ladder.py, so a
  # requested xhigh runs at high (F-150).
  mkdir -p "$TEST_TMP/home/.codex"
  printf '{"models":[{"slug":"gpt-6-sol","visibility":"list","supported_reasoning_levels":[{"effort":"high"},{"effort":"xhigh"}]}]}' \
    > "$TEST_TMP/home/.codex/models_cache.json"
  printf '#!/bin/sh\nprintf "%%s\\n" gemini-4-neon-high gemini-4-neon-xhigh\n' > "$BIN/agy"; install_fake agy
  HOME="$TEST_TMP/home" run bash "$BATS_TEST_DIRNAME/../discovery.sh" --scratchpad "$TEST_TMP/sp" --effort xhigh
  [ "$status" -eq 0 ] || false
  [ "$(cat "$TEST_TMP/sp/rungs")" = "$(printf 'codex gpt-6-sol:xhigh\ngemini gemini-4-neon-xhigh')" ]
}

@test "discovery tells an empty Gemini ladder from a failed listing" {
  # Fails if a successful listing with no model at the requested effort is blamed on agy-models.err (F-156).
  discovery_script 'echo fixture:high;' 'true;'
  run bash "$TEST_TMP/discover.sh"
  [[ "$output" == *"No Gemini model offers"* ]] || false
  [[ "$output" != *"agy-models.err"* ]] || false
  discovery_script 'echo fixture:high;' 'cat;' 'return 1;'
  run bash "$TEST_TMP/discover.sh"
  [[ "$output" == *"agy models failed"* ]]
}

# --- the loops walk each rung (KI-74) ---------------------------------------
# The scripts run under bash, which splits the rung line into one model per word.

# gemini_rungs_in <shell...>: two rungs, the first unavailable.
gemini_rungs_in() {
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$MODEL" >> "$TEST_TMP/models"; if [ "$MODEL" = gemini-4-neon-high ]; then echo "model is not supported" >&2; return 1; fi; echo "No findings.";'
  run "$@" "$TEST_TMP/gemini.sh"
  # uniq: the probe that confirms the first rung unavailable runs it a second time.
  [ "$(uniq "$TEST_TMP/models")" = "$(printf 'gemini-4-neon-high\ngemini-4-argon-high')" ]
}

@test "bash: the documented Gemini loop tries each rung in turn" {
  # Fails if the loop does not walk the rungs one model at a time under bash.
  gemini_rungs_in bash
}

# discovery_effort_in <shell...>: the user asks for max; both ladders get it,
# and the empty-ladder messages name it.
discovery_effort_in() {
  discovery_script 'printf "%s\n" "$@" > "$TEST_TMP/codex-ladder-args";' 'printf "%s\n" "$@" > "$TEST_TMP/gemini-ladder-args";'
  grep -q '^EFFORT=high' "$TEST_TMP/discover.sh" || false
  sed -i.bak 's/^EFFORT=high/EFFORT=max/' "$TEST_TMP/discover.sh"
  run "$@" "$TEST_TMP/discover.sh"
  [ "$(cat "$TEST_TMP/codex-ladder-args")" = "$(printf -- '--effort\nmax')" ] || false
  [ "$(cat "$TEST_TMP/gemini-ladder-args")" = "$(printf -- '--effort\nmax')" ] || false
  [[ "$output" == *"No Codex rung at max"* ]] || false
  [[ "$output" == *"No Gemini model offers max"* ]]
}

@test "bash: discovery passes the requested effort to both ladders and names it" {
  # Fails if a requested effort is dropped, or the messages name something else.
  discovery_effort_in bash
}

# probe_args_in <shell...>: probe.sh with a review root whose path holds a space; the fake
# preflight.sh records its argument vector.
probe_args_in() {
  probe_setup m1:high gemini-4-neon-high
  mkdir -p "$TEST_TMP/my root"
  run "$@" "$TEST_TMP/er/probe.sh" --scratchpad "$TEST_TMP" --root "$TEST_TMP/my root"
  [ "$(cat "$TEST_TMP/probe-args")" = "$(printf -- '--codex-model\nm1:high\n--gemini-model\ngemini-4-neon-high\n--timeout\n120\n--scratchpad\n%s\n--root\n%s' "$TEST_TMP" "$TEST_TMP/my root")" ]
}

@test "bash: the documented probe passes --root and its value as two arguments" {
  # Fails if the root reaches preflight.sh as anything but its own argument.
  probe_args_in bash
}

@test "the documented probe refuses to probe Codex without a review root" {
  # Fails if the probe runs Codex in the caller's folder when no root is given (KI-64).
  probe_setup m1:high ""
  run bash "$TEST_TMP/er/probe.sh" --scratchpad "$TEST_TMP"
  [ "$status" -ne 0 ] || false
  [ ! -e "$TEST_TMP/PROBED" ] || false
  [[ "$output" == *"root"* ]]
}

# --- KI-43, KI-64, KI-66, KI-71 ---------------------------------------------

@test "a ready answer with an incidental timeout note on stderr is READY" {
  # Fails if any "timed out" on stderr overrides a probe that answered (KI-43).
  fake_codex_ready
  fake_agy 'echo ready; echo "request timed out, retrying" >&2;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$(printf '%s\n' "$output" | grep '^gemini')" == *READY* ]]
}

@test "a ready answer beside a deadline or cut-off line is TIMEOUT" {
  # Control: an explicit cut-off still overrides a partial readiness token.
  local msg
  fake_codex_ready
  for msg in "print timeout: turn in progress" "[agy] print timeout after 2m0s with turn in progress; returning partial output" "probe timeout"; do
    fake_agy "echo ready; echo '$msg' >&2;"
    run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
    [[ "$(printf '%s\n' "$output" | grep '^gemini')" == *TIMEOUT* ]] || false
  done
}

@test "a Codex probe without --root is refused" {
  # Fails if Codex is probed in the caller's folder (KI-64).
  fake_codex_ready; fake_agy_ready
  run preflight --codex-model selected --gemini-model selected
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"--root"* ]]
}

@test "a --root that is not a directory is refused" {
  # Fails if a missing or file root reaches codex -C.
  fake_codex_ready; fake_agy_ready
  : > "$TEST_TMP/afile"
  run preflight --codex-model selected --root "$TEST_TMP/afile"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"not a directory"* ]]
}

@test "a Gemini id ending -low, -minimal, -none or -ultra is refused" {
  # Fails if the probe runs an effort the review never uses (KI-64).
  local s
  fake_agy_ready
  for s in low minimal none ultra; do
    run preflight --gemini-model "gemini-4-neon-$s"
    [ "$status" -eq 1 ] || { echo "$s: $output"; false; }
    [[ "$output" == *"gemini-4-neon-$s"*"refused"* ]] || false
  done
}

@test "a Gemini-only probe needs no root" {
  # Control: requiring a root for Codex does not block a Gemini-only probe.
  fake_agy_ready
  run preflight --gemini-model gemini-4-neon-high
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"gemini"*"READY"* ]]
}

@test "discovery names gemini-ladder.py when the ranker fails" {
  # Fails if a failed ranker is blamed on agy models and its empty error file (KI-71).
  discovery_script 'echo fixture:high;' 'return 3;' 'echo gemini-4-neon-high;'
  run bash "$TEST_TMP/discover.sh"
  [[ "$output" == *"gemini-ladder.py failed"* ]] || false
  [[ "$output" != *"agy models failed"* ]]
}

@test "the documented Gemini loop keeps an answer when stderr announces the print timeout setting" {
  # Fails if an "[agy] print timeout" line that is not agy's cut-off notice discards a finished answer (KI-66).
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "No findings."; echo "[agy] print timeout set to 25m0s" >&2; return 0;'
  run bash "$TEST_TMP/gemini.sh"
  [ -s "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the documented Gemini loop records each attempt's start and end state" {
  # Fails if progress.sh has only file times to judge a run by (KI-66).
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "1. half"; echo "connection reset" >&2; return 1;'
  run bash "$TEST_TMP/gemini.sh"
  local base="$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high"
  [[ "$(cat "$base.start")" =~ ^[0-9]+$ ]] || false
  [ "$(cat "$base.state")" = failed ] || false
  gemini_loop 'echo "1. half"; echo "[agy] print timeout after 25m0s with turn in progress; returning partial output" >&2; return 0;'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$base.state")" = cut-off ]
}

@test "a ready answer beside agy's print timeout setting is READY" {
  # Fails if a line that only announces the print timeout is taken for a cut-off.
  fake_codex_ready
  fake_agy 'echo ready; echo "[agy] print timeout set to 120s" >&2;'
  run preflight --root "$TEST_TMP" --codex-model selected --gemini-model selected
  [[ "$(printf '%s\n' "$output" | grep '^gemini')" == *READY* ]]
}

# --- external review pass 1 fixes ----------------------------------------------

@test "the documented Gemini loop refuses a prompt agy would truncate" {
  # Fails if a prompt over the size agy reads in full is sent, and its cut-off answer counted (pass 1, Gemini 2).
  head -c 130000 /dev/zero | tr '\0' 'x' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'touch "$TEST_TMP/AGY-RAN"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/AGY-RAN" ] || false
  [[ "$output" == *"split the chunk"* ]]
}

@test "the documented Codex loop needs a review root" {
  # Fails if the loop runs Codex with no root, in whatever folder the shell is in (Gemini 13).
  printf 'codex m1:high\ngemini \n' > "$TEST_TMP/rungs"
  printf 'prompt' > "$TEST_TMP/prompt.txt"
  printf '#!/usr/bin/env bash\ntouch "%s/CODEX-RAN"\n' "$TEST_TMP" > "$BIN/codex"; install_fake codex
  run bash "$BATS_TEST_DIRNAME/../codex-loop.sh" --scratchpad "$TEST_TMP" --mode phase --pass 1 --chunk 1 --attempt 1 --prompt-file "$TEST_TMP/prompt.txt"
  [ "$status" -ne 0 ] || false
  [ ! -e "$TEST_TMP/CODEX-RAN" ]
}

@test "the documented Gemini loop measures the prompt in bytes" {
  # Fails if a multibyte prompt under the character limit but over the byte limit is sent (pass 2, Codex 8).
  python3 -I -X utf8 -c "import sys; open(sys.argv[1],'w',encoding='utf-8').write('é'*70000)" "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'touch "$TEST_TMP/AGY-RAN"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/AGY-RAN" ]
}

@test "the documented Gemini loop measures the request it sends, not the prompt file" {
  # Fails if the size guard counts the prompt's bytes rather than the request's: 60,000 quote
  # marks are 60,000 bytes of prompt and over 120,000 once JSON escapes each one.
  head -c 60000 /dev/zero | tr '\0' '"' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'touch "$TEST_TMP/AGY-RAN"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/AGY-RAN" ] || false
  [[ "$output" == *"split the chunk"* ]]
}

@test "the documented Gemini loop does not send a prompt it cannot encode, or one with nothing in it" {
  # Fails if a prompt that is not UTF-8, or holds only whitespace, still reaches agy.
  printf 'caf\351\n' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'touch "$TEST_TMP/AGY-RAN"; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$status" -eq 1 ] && [[ "$output" == *"UTF-8"* ]] || { echo "$output"; false; }
  printf ' \n\t\n' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  run bash "$TEST_TMP/gemini.sh"
  [ "$status" -eq 1 ] && [[ "$output" == *"whitespace"* ]] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/AGY-RAN" ]
}

@test "the documented Codex loop with an empty ladder needs no root" {
  # Fails if a run with no Codex rung stops on the root before the Gemini half (Codex 17).
  printf 'codex \ngemini gemini-4-neon-high\n' > "$TEST_TMP/rungs"
  run bash -c 'bash "$1" --scratchpad "$2" --mode phase --pass 1 --chunk 1 --attempt 1 --prompt-file "$2/none" && echo AFTER-LOOP' \
    _ "$BATS_TEST_DIRNAME/../codex-loop.sh" "$TEST_TMP"
  [[ "$output" == *"AFTER-LOOP"* ]]
}

@test "discovery that stops early leaves no rung file from an earlier run" {
  # Fails if a discovery that refuses (here: a ladder script missing) leaves the previous run's
  # rungs in place, for the loops to read as current.
  er="$TEST_TMP/er-stale"; mkdir -p "$er"
  python3 -I -X utf8 "$BATS_TEST_DIRNAME/../scratchpad.py" ensure "$TEST_TMP/sp-stale"
  cp "$BATS_TEST_DIRNAME/../discovery.sh" "$BATS_TEST_DIRNAME/../scratchpad.py" "$er/"
  printf 'codex old:max\ngemini old-max\n' > "$TEST_TMP/sp-stale/rungs"
  run bash "$er/discovery.sh" --scratchpad "$TEST_TMP/sp-stale"
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/sp-stale/rungs" ]
}

# loop_fixture: a scratchpad with a rung file ($1) and a chunk-1 prompt for both loops.
loop_fixture() {
  SP="$TEST_TMP/sp loop"; mkdir -p "$SP" "$TEST_TMP/root"
  printf '%b' "$1" > "$SP/rungs"
  printf 'the prompt text\n' > "$SP/gemini_prompt_p1_c1.txt"
  printf 'the prompt text\n' > "$SP/codex_prompt.txt"
  ER="$BATS_TEST_DIRNAME/.."
}

@test "the Codex loop sends the prompt on stdin, not as an argument" {
  # Fails if the prompt goes into codex's argument list, where a long one exceeds the OS limit.
  loop_fixture 'codex m1:high\ngemini \n'
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/argv"; cat > "%s/stdin"\nfor a; do case "$prev" in -o) echo "No findings." > "$a";; esac; prev="$a"; done\n' "$TEST_TMP" "$TEST_TMP" > "$BIN/codex"
  install_fake codex
  run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
    --attempt 1 --prompt-file "$SP/codex_prompt.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/stdin")" = "the prompt text" ]
  ! grep -qF 'the prompt text' "$TEST_TMP/argv"
}

@test "the loops and the probe refuse a rung that is not a model name, and an incomplete rung file" {
  # Fails if any of the three readers lets a rung with a glob, a slash or a leading dash reach a
  # file name or a CLI, or reads a rung file missing a reviewer's line as an empty ladder.
  for t in agy codex; do printf '#!/bin/sh\ntouch "%s/RAN"\n' "$TEST_TMP" > "$BIN/$t"; install_fake "$t"; done
  mkdir -p "$TEST_TMP/er"; cp "$BATS_TEST_DIRNAME/../"{codex-loop,gemini-loop,probe}.sh "$BATS_TEST_DIRNAME/../"{rungs,deadline,agy_stream}.py "$TEST_TMP/er/"
  # Every helper the loops check for is here, so a rung the reader let through would reach a fake.
  printf '#!/bin/sh\ntouch "%s/RAN"\n' "$TEST_TMP" > "$TEST_TMP/er/preflight.sh"
  cd "$TEST_TMP"; touch m1   # a glob rung m* would expand to this name
  for rungs in 'codex \ngemini ../../victim\n' 'codex m*\ngemini \n' 'codex -x:high\ngemini \n' 'codex m1:high\n'; do
    loop_fixture "$rungs"
    run bash "$TEST_TMP/er/gemini-loop.sh" --scratchpad "$SP" --mode phase --pass 1 --chunk 1 --attempt 1
    [ "$status" -eq 1 ] || { echo "gemini-loop | $rungs: $status $output"; false; }
    run bash "$TEST_TMP/er/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 \
      --chunk 1 --attempt 1 --prompt-file "$SP/codex_prompt.txt"
    [ "$status" -eq 1 ] || { echo "codex-loop | $rungs: $status $output"; false; }
    run bash "$TEST_TMP/er/probe.sh" --scratchpad "$SP" --root "$TEST_TMP/root"
    [ "$status" -eq 1 ] || { echo "probe | $rungs: $status $output"; false; }
  done
  [ ! -e "$TEST_TMP/RAN" ]
}

@test "the Gemini loop reads the prompt for its own pass and chunk" {
  # Fails if the loop reads another pass's or chunk's prompt file than the one it is asked for.
  loop_fixture 'codex \ngemini g1-high\n'
  printf 'PASS-ONE\n' > "$SP/gemini_prompt_p1_c1.txt"; printf 'PASS-TWO-CHUNK-TWO\n' > "$SP/gemini_prompt_p2_c2.txt"
  fake_agy 'printf "%s" "$PROMPT" > "$TEST_TMP/sent"; echo "No findings.";'
  run bash "$ER/gemini-loop.sh" --scratchpad "$SP" --mode phase --pass 2 --chunk 2 --attempt 1
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/sent")" = "PASS-TWO-CHUNK-TWO" ]
}

@test "a Codex attempt that stops early leaves no answer from an earlier run of it" {
  # Fails if a rerun of the same Codex attempt that stops at the prompt check keeps the earlier
  # answer and its state under this attempt's name.
  loop_fixture 'codex m1:high\ngemini \n'
  printf 'old answer\n' > "$SP/codex_phase_p1_c1_a1_m1_high.txt"; echo done > "$SP/codex_phase_p1_c1_a1_m1_high.state"
  run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
    --attempt 1 --prompt-file "$SP/no-such-prompt.txt"
  [ "$status" -eq 1 ] || false
  [ ! -e "$SP/codex_phase_p1_c1_a1_m1_high.txt" ] && [ ! -e "$SP/codex_phase_p1_c1_a1_m1_high.state" ]
}

@test "a Gemini attempt that stops early leaves no answer from an earlier run of it" {
  # Fails if a rerun of the same attempt that stops at the prompt check keeps the earlier
  # answer and its done state under this attempt's name.
  loop_fixture 'codex \ngemini g1-high\n'
  printf 'old answer\n' > "$SP/gemini_phase_p1_c1_a1_g1-high.txt"; echo done > "$SP/gemini_phase_p1_c1_a1_g1-high.state"
  rm "$SP/gemini_prompt_p1_c1.txt"
  run bash "$ER/gemini-loop.sh" --scratchpad "$SP" --mode phase --pass 1 --chunk 1 --attempt 1
  [ "$status" -eq 1 ] || false
  [ ! -e "$SP/gemini_phase_p1_c1_a1_g1-high.txt" ] && [ ! -e "$SP/gemini_phase_p1_c1_a1_g1-high.state" ]
}

@test "discovery keeps a new scratchpad private, refuses an unknown effort, and needs no HOME for help" {
  # Fails if the scratchpad it creates is readable by other users, an effort outside the four
  # levels runs the ladders, or --help dies on an unset HOME.
  run bash "$BATS_TEST_DIRNAME/../discovery.sh" --scratchpad "$TEST_TMP/new pad" --effort bogus
  [ "$status" -eq 64 ] || false
  [ ! -e "$TEST_TMP/new pad" ]
  printf '#!/bin/sh\nexit 1\n' > "$BIN/agy"; install_fake agy
  run bash -c 'umask 022; exec bash "$0" --scratchpad "$1" --codex-cache "$2"' \
    "$BATS_TEST_DIRNAME/../discovery.sh" "$TEST_TMP/new pad" "$TEST_TMP/none.json"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  # POSIX mode only: on Windows the pad is guarded by its ACL, which scratchpad.bats checks.
  [ -n "${NATIVE:-}" ] \
    || [ "$(python3 -I -c 'import os, stat, sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode)))' "$TEST_TMP/new pad")" = 0o700 ] || false
  run env -i PATH=/usr/bin:/bin bash "$BATS_TEST_DIRNAME/../discovery.sh" --help
  [ "$status" -eq 0 ] || false
}

# --- the Gemini prompt on stdin, with no tools (W-03, KI-159) ------------------------------

@test "the Gemini loop sends a 50,000-byte prompt on stdin, with the deny-all settings" {
  # Fails if the prompt reaches agy anywhere but stdin (an argument passes Windows' 32 KB command
  # line), arrives changed, or the session runs without settings that deny every tool.
  python3 -I -X utf8 -c 'import sys; open(sys.argv[1], "w", encoding="utf-8").write(("review é \"this\"\n" * 4000)[:50000] + "TAIL")' \
    "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$@" > "$TEST_TMP/argv"; printf "%s" "$PROMPT" > "$TEST_TMP/seen"; prev=""; for a; do [ "$prev" = --settings ] && cp "$a" "$TEST_TMP/settings"; prev="$a"; done; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  cmp -s "$TEST_TMP/seen" "$TEST_TMP/gemini_prompt_p1_c1.txt" || { echo "the prompt differs"; false; }
  ! grep -qF 'TAIL' "$TEST_TMP/argv" || false
  grep -qx -- '--input-format' "$TEST_TMP/argv" && grep -qx -- '--output-format' "$TEST_TMP/argv" || false
  python3 -I -X utf8 -c 'import json, sys; p = json.load(open(sys.argv[1]))["permissions"]; assert p["allow"] == [] and "command(*)" in p["deny"], p' \
    "$TEST_TMP/settings"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt")" = "No findings." ]
}

@test "the Gemini loop does not count an answer from a session where a tool ran" {
  # Fails if the loop keeps an answer whose stream shows a tool step that reached DONE.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop "cat '$BATS_TEST_DIRNAME/fixtures/agy-stream/tool-done.ndjson';"
  run bash "$TEST_TMP/gemini.sh"
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ] || false
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = failed ] || false
  [[ "$output" == *"ran"* ]]
}

@test "the Gemini loop ends a run past its bound and records it cut off" {
  # Fails if a hung agy holds the loop past deadline.py's bound, or the hang is not recorded.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'sleep 30;'
  sed -i.bak 's/--attempt 1$/--attempt 1 --timeout 3/' "$TEST_TMP/gemini.sh"
  local started=$SECONDS
  run bash "$TEST_TMP/gemini.sh"
  [ "$((SECONDS - started))" -lt 15 ] || { echo "took $((SECONDS - started))s"; false; }
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = cut-off ] || false
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the Gemini loop downshifts on an availability phrase only after a probe confirms it" {
  # Fails if a refusal quoted on stderr (it can come from the material under review) moves the
  # review to a weaker rung while the probe shows the rung answering.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$MODEL" >> "$TEST_TMP/models"; [ "$PROMPT" = "Reply with the single word: ready" ] && { echo ready; return 0; }; echo "the model is not supported" >&2; return 1;'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = failed ] || { echo "$output"; false; }
  ! grep -qx gemini-4-argon-high "$TEST_TMP/models" || { cat "$TEST_TMP/models"; false; }
  [[ "$output" == *"did not confirm"* ]]
}

# --- coverage only from a verified answer; rung files read safely (KI-159) ---------------

windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }

# readers_refuse <rung file content as printf %b>: each rung reader on that file, with codex and agy
# faked to touch RAN. Fails the test if any reader starts a reviewer or exits 0.
readers_refuse() {
  for t in agy codex; do printf '#!/bin/sh\ntouch "%s/RAN"\n' "$TEST_TMP" > "$BIN/$t"; install_fake "$t"; done
  loop_fixture "$1"
  run bash "$ER/gemini-loop.sh" --scratchpad "$SP" --mode phase --pass 1 --chunk 1 --attempt 1
  [ "$status" -eq 1 ] || { echo "gemini-loop: $status $output"; return 1; }
  run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 \
    --chunk 1 --attempt 1 --prompt-file "$SP/codex_prompt.txt"
  [ "$status" -eq 1 ] || { echo "codex-loop: $status $output"; return 1; }
  run bash "$ER/probe.sh" --scratchpad "$SP" --root "$TEST_TMP/root"
  [ "$status" -eq 1 ] || { echo "probe: $status $output"; return 1; }
  [ ! -e "$TEST_TMP/RAN" ] || { echo "a reviewer ran"; return 1; }
}

@test "a NUL byte or a flag-shaped segment in the rung file starts no reviewer" {
  # Fails if the shell drops a NUL and rebuilds a valid name from what is left, or a rung's
  # effort segment may start with a dash.
  readers_refuse 'codex m1\0x:high\ngemini \n' || false
  readers_refuse 'codex \ngemini g1\0-high\n' || false
  readers_refuse 'codex m1:-x\ngemini \n' || false
  readers_refuse 'codex m1:\ngemini \n' || false
}

@test "a FIFO named rungs returns at once and starts no reviewer" {
  # Fails if a rung reader opens the rung file before checking it is a regular file, and blocks
  # on a FIFO no one writes.
  windows && skip "Git Bash has no real FIFOs"
  for t in agy codex; do printf '#!/bin/sh\ntouch "%s/RAN"\n' "$TEST_TMP" > "$BIN/$t"; install_fake "$t"; done
  loop_fixture 'codex m1:high\ngemini g1-high\n'
  rm "$SP/rungs"; mkfifo "$SP/rungs"
  local script pid loop=(--mode phase --pass 1 --chunk 1 --attempt 1)
  for script in gemini-loop codex-loop probe; do
    case "$script" in
      gemini-loop) bash "$ER/$script.sh" --scratchpad "$SP" "${loop[@]}" ;;
      codex-loop) bash "$ER/$script.sh" --scratchpad "$SP" --root "$TEST_TMP/root" "${loop[@]}" --prompt-file "$SP/codex_prompt.txt" ;;
      probe) bash "$ER/$script.sh" --scratchpad "$SP" --root "$TEST_TMP/root" ;;
    esac >/dev/null 2>&1 & pid=$!
    for _ in $(seq 1 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$pid" 2>/dev/null; then kill "$pid"; : > "$SP/rungs" & sleep 0.2; echo "$script blocked"; false; fi
  done
  [ ! -e "$TEST_TMP/RAN" ]
}

@test "the Codex loop counts only an answer that is a findings list or No findings." {
  # Fails if a whitespace answer, or prose that is not the list the output contract asks for,
  # is marked done and counted as coverage.
  loop_fixture 'codex m1:high\ngemini \n'
  local answer state
  for answer in '   \n\n' 'Sure, I will review this shortly.\n'; do
    printf '#!/bin/sh\nfor a; do case "$prev" in -o) printf "%s" > "$a";; esac; prev="$a"; done\ncat > /dev/null\n' "$answer" > "$BIN/codex"
    install_fake codex
    run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
      --attempt 1 --prompt-file "$SP/codex_prompt.txt"
    state="$(cat "$SP/codex_phase_p1_c1_a1_m1_high.state")"
    [ "$state" = failed ] || { echo "answer '$answer': state $state"; false; }
  done
  for answer in 'No findings.\n' '## Findings\n\n1. **[High]** a finding\n'; do
    printf '#!/bin/sh\nfor a; do case "$prev" in -o) printf "%s" > "$a";; esac; prev="$a"; done\ncat > /dev/null\n' "$answer" > "$BIN/codex"
    run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
      --attempt 1 --prompt-file "$SP/codex_prompt.txt"
    [ "$(cat "$SP/codex_phase_p1_c1_a1_m1_high.state")" = done ] || { echo "answer '$answer' not done"; false; }
  done
}

@test "the Gemini loop counts only an answer that is a findings list or No findings." {
  # Fails if prose that is not the list the output contract asks for is marked done.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "Sure, I will review this shortly.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = failed ] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.txt" ]
}

@test "the loops count a findings list written with Markdown emphasis or a heading" {
  # Fails if a review whose items open with **1. or ### 1., or a bold **No findings.**, is set
  # aside as failed: models write the list that way, and the pass then loses its coverage.
  loop_fixture 'codex m1:high\ngemini \n'
  local answer
  for answer in '**1. Missing guard** in store.py\n' '**1.** Missing guard\n' '### 1. A finding\n' '- 1. A finding\n' '**No findings.**\n'; do
    # printf --: the answer is the fake's format string, and one opening with - is not an option.
    printf '#!/bin/sh\nfor a; do case "$prev" in -o) printf -- "%s" > "$a";; esac; prev="$a"; done\ncat > /dev/null\n' "$answer" > "$BIN/codex"
    install_fake codex
    run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
      --attempt 1 --prompt-file "$SP/codex_prompt.txt"
    [ "$(cat "$SP/codex_phase_p1_c1_a1_m1_high.state")" = done ] || { echo "codex answer '$answer' not done"; false; }
  done
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'echo "**1. Missing guard** in store.py";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = done ] || { echo "$output"; false; }
}

@test "a Gemini probe whose run reports an unavailable model is UNAVAILABLE, not NO ANSWER" {
  # Fails if agy exits 0 with an ERROR result and an availability message on stderr, and the
  # probe reports NO ANSWER: the loops downshift only on UNAVAILABLE, so the next rung never runs.
  printf '#!/usr/bin/env bash\ncat > /dev/null\necho "error: model is not supported" >&2\nprintf "%%s\\n" %q\n' \
    '{"event":"result","result":{"conversation_id":"c","status":"ERROR","response":""}}' > "$BIN/agy"
  install_fake agy
  run preflight --gemini-model gemini-4-neon-high
  [[ "$output" == *"gemini"*"UNAVAILABLE"* ]] || { echo "$output"; false; }
}

@test "the Gemini loop sets agy's print timeout inside a short bound" {
  # Fails if a --timeout of 120 seconds or less gives agy the same print timeout as deadline.py's
  # bound, so the two race and a cut-off can end as exit 124 instead of agy's own notice.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'printf "%s\n" "$@" > "$TEST_TMP/argv"; echo "No findings.";'
  sed -i.bak 's/--attempt 1$/--attempt 1 --timeout 90/' "$TEST_TMP/gemini.sh"
  run bash "$TEST_TMP/gemini.sh"
  local print; print="$(sed -n '/^--print-timeout$/{n;p;}' "$TEST_TMP/argv")"
  [ -n "$print" ] || { cat "$TEST_TMP/argv"; false; }
  [ "${print%s}" -lt 90 ] || { echo "print timeout $print"; false; }
}

@test "the documented failure probe ends at its deadline" {
  # Fails if the probe runs codex directly, so a hung probe holds the session (KI-159).
  printf '#!/bin/sh\nsleep 30\n' > "$BIN/codex"; install_fake codex
  python3 -X utf8 - "$BATS_TEST_DIRNAME/../SKILL.md" "$TEST_TMP/probe.sh" "$TEST_TMP" <<'PY'
import pathlib, sys
sys.path.insert(0, str(pathlib.Path(sys.argv[1]).resolve().parents[2] / 'tests')); from fence import fence
code = fence(sys.argv[1], 'failure-probe')
skill_dir = str(pathlib.Path(sys.argv[1]).resolve().parent)
assert 'deadline.py" 120 ' in code, code
for k, v in (('<slug>', 'selected'), ('<effort>', 'high'), ('<the root codex-root.sh printed>', sys.argv[3]),
             ('${SKILL_DIR:?set SKILL_DIR to the folder holding this SKILL.md}', skill_dir), ('deadline.py" 120 ', 'deadline.py" 2 ')):
    code = code.replace(k, v)
open(sys.argv[2], 'w', encoding='utf-8', newline='\n').write(code)   # bash reads LF
PY
  local started=$SECONDS
  run bash "$TEST_TMP/probe.sh"
  [ "$status" -eq 124 ] || { echo "$status $output"; false; }
  [ "$((SECONDS - started))" -lt 15 ]
}

# --- from the phase's external review (pass 1) -------------------------------------------

@test "the Gemini loop downshifts when a run that exits 0 reports an unavailable model" {
  # Fails if agy exits 0 with an ERROR result and an availability message on stderr, and the
  # loop records the rung failed and stops: the probe calls that rung UNAVAILABLE, so the next
  # rung should answer.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'if [ "$MODEL" = gemini-4-neon-high ]; then echo "error: model is not supported" >&2; printf "%s\n" "{\"event\":\"result\",\"result\":{\"conversation_id\":\"c\",\"status\":\"ERROR\",\"response\":\"\"}}"; return 0; fi; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = unavailable ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-argon-high.state")" = done ] || { echo "$output"; false; }
}

# --- from the phase's external review (pass 2) -------------------------------------------

@test "a run where a tool ran is kept as failed, even when stderr names an unavailable model" {
  # Fails if the loop sends every failed stream with an availability phrase to the probe: the
  # probe confirms the model unavailable, and the stream that recorded a denied tool running is
  # deleted as the loop moves on.
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop 'if [ "$MODEL" = gemini-4-neon-high ]; then echo "error: model is not supported" >&2; if [ "$PROMPT" = "Reply with the single word: ready" ]; then printf "%s\n" "{\"event\":\"result\",\"result\":{\"conversation_id\":\"c\",\"status\":\"ERROR\",\"response\":\"\"}}"; return 0; fi; printf "%s\n" "{\"event\":\"step_update\",\"step_update\":{\"step_type\":\"tool\",\"state\":\"DONE\",\"tool_name\":\"run_command\"}}" "{\"event\":\"result\",\"result\":{\"conversation_id\":\"c\",\"status\":\"SUCCESS\",\"response\":\"No findings.\"}}"; return 0; fi; echo "No findings.";'
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = failed ] || { echo "$output"; false; }
  grep -q run_command "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.partial" || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-argon-high.state" ] || false
}

@test "agy runs outside the caller's folder, so it loads no workspace rules from there" {
  # Fails if the loop or the probe starts agy in the folder the review was run from (the
  # repository), where agy reads the workspace's own rules into the session.
  mkdir -p "$TEST_TMP/repo" && touch "$TEST_TMP/repo/WORKSPACE-MARKER"
  printf 'prompt' > "$TEST_TMP/gemini_prompt_p1_c1.txt"
  gemini_loop '[ -e WORKSPACE-MARKER ] && touch "$TEST_TMP/SAW-WORKSPACE"; [ "$PROMPT" = "Reply with the single word: ready" ] && { echo ready; return 0; }; echo "No findings.";'
  cd "$TEST_TMP/repo"
  run bash "$TEST_TMP/gemini.sh"
  [ "$(cat "$TEST_TMP/gemini_phase_p1_c1_a1_gemini-4-neon-high.state")" = done ] || { echo "$output"; false; }
  run preflight --gemini-model gemini-4-neon-high
  [[ "$output" == *"gemini"*"READY"* ]] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/SAW-WORKSPACE" ] || false
}

@test "the Codex loop ends a run past its bound" {
  # Fails if codex runs outside deadline.py, so a hung review holds the loop with no bound and
  # leaves its process tree behind.
  loop_fixture 'codex m1:high\ngemini \n'
  printf '#!/bin/sh\ncat > /dev/null\nsleep 30\n' > "$BIN/codex"; install_fake codex
  local started=$SECONDS
  run bash "$ER/codex-loop.sh" --scratchpad "$SP" --root "$TEST_TMP/root" --mode phase --pass 1 --chunk 1 \
    --attempt 1 --prompt-file "$SP/codex_prompt.txt" --timeout 3
  [ "$((SECONDS - started))" -lt 15 ] || { echo "took $((SECONDS - started))s: $output"; false; }
  [ "$(cat "$SP/codex_phase_p1_c1_a1_m1_high.state")" = cut-off ] || { echo "$output"; false; }
  [ ! -s "$SP/codex_phase_p1_c1_a1_m1_high.txt" ]
}

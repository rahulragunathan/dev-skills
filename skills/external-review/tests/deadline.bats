#!/usr/bin/env bats
#
# deadline.py runs one reviewer CLI under a deadline and ends its whole process tree, on every
# OS: a process group on POSIX, a Job Object on Windows. The fake it runs is a native launcher
# (helpers/native-fakes.py) for the bash script in $FAKE_BIN/fake, so Windows starts it the way
# it starts codex.exe. Every test names the condition that turns it red.

bats_require_minimum_version 1.5.0

setup_file() {
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export NATIVE="$(mktemp -d)"
  python3 -I -X utf8 "$here/helpers/native-fakes.py" "$NATIVE/fakes" fake >/dev/null
}

teardown_file() { [ -n "${NATIVE:-}" ] && rm -rf "$NATIVE"; }

setup() {
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export DEADLINE="$(dirname "$here")/deadline.py"
  # A space and a non-ASCII letter in every path the fake sees.
  export TEST_TMP="$(mktemp -d)/w é"
  mkdir -p "$TEST_TMP"
  export FAKE_BIN="$TEST_TMP/fake bin"
  mkdir -p "$FAKE_BIN"
  export PATH="$NATIVE/fakes/bin:$PATH"
  if windows; then FAKE_BASH="$(cygpath -w "$(command -v bash)")"; export FAKE_BASH; fi
}

teardown() { cd /; [ -n "${TEST_TMP:-}" ] && rm -rf "$(dirname "$TEST_TMP")"; }

windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }

fake() { printf '#!/usr/bin/env bash\n%s\n' "$1" > "$FAKE_BIN/fake"; }

# The grandchild the fake leaves running: a bash that records its own PID, then sleeps.
GRANDCHILD='bash -c '\''[ -r /proc/$$/winpid ] && cat /proc/$$/winpid > "$1/gc.winpid"; echo $$ > "$1/gc.pid"; sleep 30'\'' _ "$TEST_TMP" &
for _ in $(seq 1 100); do [ -s "$TEST_TMP/gc.pid" ] && break; sleep 0.1; done'

grandchild_alive() {
  if windows; then
    local pid; pid="$(cat "$TEST_TMP/gc.winpid")"
    tasklist //FI "PID eq $pid" //NH | grep -qw "$pid"
  else
    kill -0 "$(cat "$TEST_TMP/gc.pid")" 2>/dev/null
  fi
}

# The grandchild is gone, checked for up to five seconds.
grandchild_gone() {
  for _ in $(seq 1 20); do grandchild_alive || return 0; sleep 0.25; done
  return 1
}

@test "a child past the deadline exits 124, and the grandchild it started is gone" {
  # Fails if the timeout ends only the child (or nothing: on Windows os.killpg does not exist),
  # leaving the reviewer's own children running.
  fake "$GRANDCHILD
wait"
  run --separate-stderr python3 -I -X utf8 "$DEADLINE" 5 fake
  [ "$status" -eq 124 ] || { echo "$output / $stderr"; false; }
  [[ "$stderr" == *"probe timeout"* ]] || { echo "$stderr"; false; }
  [ -s "$TEST_TMP/gc.pid" ] || { echo "the grandchild never ran"; false; }
  grandchild_gone || { echo "the grandchild outlived the deadline"; false; }
}

@test "a child that exits while its grandchild runs leaves no grandchild behind" {
  # Fails if deadline.py ends the tree only on a timeout, so a reviewer's detached helper
  # outlives a normal exit and holds the scratchpad.
  fake "$GRANDCHILD
exit 0"
  run --separate-stderr python3 -I -X utf8 "$DEADLINE" 30 fake
  [ "$status" -eq 0 ] || { echo "$output / $stderr"; false; }
  [ -s "$TEST_TMP/gc.pid" ] || { echo "the grandchild never ran"; false; }
  grandchild_gone || { echo "the grandchild outlived its parent"; false; }
}

@test "the child's arguments and exit status pass through unchanged" {
  # Fails if deadline.py re-quotes, splits or re-encodes an argument, or replaces the child's
  # exit status with its own.
  fake 'for a in "$@"; do printf "<%s>\n" "$a"; done > "$TEST_TMP/args.txt"; exit 7'
  run python3 -I -X utf8 "$DEADLINE" 30 fake "two words" "é" '"quoted"' ""
  [ "$status" -eq 7 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/args.txt")" = $'<two words>\n<é>\n<"quoted">\n<>' ] || { cat "$TEST_TMP/args.txt"; false; }
}

@test "a variable from the caller reaches the child under its own name, mixed case included" {
  # Fails if deadline.py hands the child a copied env=: on Windows os.environ holds every name
  # in upper case, so the child sees REVIEW_MIXED_CASE (2.7.1's telemetry setting).
  fake 'env > "$TEST_TMP/env.txt"'
  Review_Mixed_Case=kept run python3 -I -X utf8 "$DEADLINE" 30 fake
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qx 'Review_Mixed_Case=kept' "$TEST_TMP/env.txt" || { grep -i review "$TEST_TMP/env.txt"; false; }
}

@test "a program on no PATH entry exits 127 and names it" {
  # Fails if a missing reviewer CLI surfaces as a Python traceback instead of a line naming it.
  run -127 --separate-stderr python3 -I -X utf8 "$DEADLINE" 30 no-such-reviewer-cli
  [ "$status" -eq 127 ] || { echo "$output / $stderr"; false; }
  [[ "$stderr" == *"no-such-reviewer-cli"* ]] || { echo "$stderr"; false; }
  [[ "$stderr" != *"Traceback"* ]] || { echo "$stderr"; false; }
}

@test "on Windows, a .cmd is refused before it runs" {
  # Fails if deadline.py starts a batch file, whose arguments cmd.exe would parse again (the npm
  # codex.cmd shim).
  windows || skip "batch files exist only on Windows"
  mkdir -p "$TEST_TMP/batch"
  printf '@echo off\r\necho ran> "%%~dp0ran.txt"\r\n' > "$TEST_TMP/batch/batchonly.cmd"
  PATH="$TEST_TMP/batch:$PATH" run --separate-stderr python3 -I -X utf8 "$DEADLINE" 30 batchonly
  [ "$status" -eq 126 ] || { echo "$output / $stderr"; false; }
  [[ "$stderr" == *".cmd"* ]] || { echo "$stderr"; false; }
  run --separate-stderr python3 -I -X utf8 "$DEADLINE" 30 "$(cygpath -m "$TEST_TMP/batch/batchonly.cmd")"
  [ "$status" -eq 126 ] || { echo "$output / $stderr"; false; }
  [ ! -e "$TEST_TMP/batch/ran.txt" ] || false
}

@test "on POSIX, a TERM to deadline.py ends the child's whole group" {
  # Fails if a signal stops deadline.py without ending the group, so the reviewer keeps running
  # after its caller gave up.
  windows && skip "Windows has no TERM; the job ends the tree when deadline.py exits"
  fake "$GRANDCHILD
wait"
  python3 -I -X utf8 "$DEADLINE" 30 fake & local pid=$!
  for _ in $(seq 1 100); do [ -s "$TEST_TMP/gc.pid" ] && break; sleep 0.1; done
  [ -s "$TEST_TMP/gc.pid" ] || { echo "the grandchild never ran"; false; }
  kill -TERM "$pid"
  local rc=0; wait "$pid" || rc=$?
  [ "$rc" -eq 143 ] || { echo "rc=$rc"; false; }
  grandchild_gone || { echo "the grandchild outlived the signal"; false; }
}

@test "a failed job setup starts nothing" {
  # Fails if deadline.py goes on to start the reviewer when Windows refuses to put it in the job,
  # so a timeout could not end the tree. Runs on every OS: the kernel32 calls are faked.
  run --separate-stderr python3 -I -X utf8 - "$DEADLINE" <<'PY'
import importlib.util, sys, types
spec = importlib.util.spec_from_file_location("deadline", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
started = []
m.subprocess.Popen = lambda *a, **k: started.append(a) or sys.exit("Popen was called")
def ok(*args): return 1
def refuse(*args): return 0
fake = types.SimpleNamespace(CreateJobObjectW=ok, SetInformationJobObject=ok,
                             AssignProcessToJobObject=refuse, GetCurrentProcess=ok,
                             TerminateJobObject=ok, CloseHandle=ok)
code = m.run_windows(["fake"], 30, kernel32=fake)
print(code, len(started))
PY
  [ "$status" -eq 0 ] || { echo "$output / $stderr"; false; }
  [ "$output" = "126 0" ] || { echo "$output / $stderr"; false; }
  [[ "$stderr" == *"job"* ]] || { echo "$stderr"; false; }
}

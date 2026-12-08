#!/usr/bin/env bats
#
# The review scratchpad holds the material sent to the reviewers and their answers, so it is
# private from the moment it exists, on every OS. Every test names the condition that turns it
# red.

bats_require_minimum_version 1.5.0

setup() {
  unset CLAUDE_PLUGIN_ROOT
  export TEST_TMP="$(mktemp -d)"
  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export ER="$(dirname "$here")"
  export PAD="$TEST_TMP/pad"
  # discovery.sh reads the reviewers' listings; fakes keep the network out of it.
  mkdir -p "$TEST_TMP/bin"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_TMP/bin/agy"; chmod +x "$TEST_TMP/bin/agy"
  export PATH="$TEST_TMP/bin:$PATH"
}

teardown() { cd /; [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"; }

windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }

# This account as Windows names it: "name","SID". Git Bash's own whoami takes no /user.
win_whoami() { MSYS_NO_PATHCONV=1 "$(cygpath -u "$SYSTEMROOT")/System32/whoami.exe" /user /fo csv /nh | tr -d '\r'; }

discover() { bash "$ER/discovery.sh" --scratchpad "$1" --codex-cache "$TEST_TMP/no-cache.json"; }

# The access entries on a Windows path, one per line, without icacls's header and summary.
acl_entries() {
  MSYS_NO_PATHCONV=1 icacls "$(cygpath -w "$1")" | sed -e '/^Successfully processed/d' -e '/^$/d' \
    | sed -e "s|^$(cygpath -w "$1" | sed 's/[\\.]/\\&/g')||" -e 's/^ *//'
}

# The entries are this account's, and otherwise only SYSTEM's and Administrators', which can
# read any file whatever its list says (English names, as on the CI runner).
private_entries() {
  local me line found=""
  me="$(win_whoami | cut -d, -f1 | tr -d '"' | tr 'A-Z' 'a-z')"
  while IFS= read -r line; do
    case "$(printf '%s' "$line" | tr 'A-Z' 'a-z')" in
      "$me":*) found=1 ;;
      'nt authority\system:'*|'builtin\administrators:'*) ;;
      *) echo "another principal: $line"; return 1 ;;
    esac
  done <<< "$1"
  [ -n "$found" ] || { echo "no entry for $me in: $1"; return 1; }
}

@test "a new scratchpad is private" {
  # Fails if discovery creates the pad with the parent's access: on Windows, mkdir -m is ignored
  # and the pad inherits the temp folder's entries.
  run discover "$PAD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  if windows; then
    private_entries "$(acl_entries "$PAD")" || false
  else
    [ "$(stat -c %a "$PAD" 2>/dev/null || stat -f %Lp "$PAD")" = 700 ] || false
  fi
}

@test "an existing scratchpad open to others is refused before anything in it is removed" {
  # Fails if discovery takes an existing pad as it finds it, and clears its rung file.
  windows && skip "POSIX modes; the Windows case is the second-entry test"
  mkdir -m 755 "$PAD"
  printf 'codex old\ngemini old\n' > "$PAD/rungs"
  run discover "$PAD"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *"refused"* ]] || false
  [ "$(head -1 "$PAD/rungs")" = "codex old" ] || false
}

@test "a scratchpad that is a link is refused" {
  # Fails if discovery follows a link and writes the rung file wherever it points.
  mkdir "$TEST_TMP/target"   # Git Bash cannot apply -m on Windows
  if windows; then
    python3 -I -c 'import _winapi, sys; _winapi.CreateJunction(sys.argv[1], sys.argv[2])' \
      "$(cygpath -w "$TEST_TMP/target")" "$(cygpath -w "$PAD")"
  else
    ln -s "$TEST_TMP/target" "$PAD"
  fi
  run discover "$PAD"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *"refused"* ]] || false
  [ ! -e "$TEST_TMP/target/rungs" ] || false
}

@test "on Windows, an existing folder open only to this account, SYSTEM and Administrators is accepted" {
  # Fails if the check demands a single entry and refuses an ordinary private folder under
  # %TEMP%, which always grants SYSTEM and Administrators too.
  windows || skip "Windows access lists"
  mkdir "$PAD"
  me="$(win_whoami | cut -d, -f2 | tr -d '"')"
  MSYS_NO_PATHCONV=1 icacls "$(cygpath -w "$PAD")" /inheritance:r /grant:r "*$me:(OI)(CI)F" \
    '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' >/dev/null
  run discover "$PAD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "on Windows, a second principal's entry on the scratchpad makes it refused" {
  # Fails if discovery accepts a pad another account can read.
  windows || skip "Windows access lists"
  run discover "$PAD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  MSYS_NO_PATHCONV=1 icacls "$(cygpath -w "$PAD")" /grant '*S-1-1-0:(R)' >/dev/null
  run discover "$PAD"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *"refused"* ]] || false
}

@test "on Windows, a file created in the scratchpad gets only the pad's private entries" {
  # Fails if what is written inside the pad keeps entries from the temp folder above it.
  windows || skip "Windows access lists"
  run discover "$PAD"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  printf 'x\n' > "$PAD/inside.txt"
  private_entries "$(acl_entries "$PAD/inside.txt")" || false
}

@test "on Windows, a folder a detached child still holds is left with a note" {
  # Fails if removing a scratch folder that a reviewer's leftover process holds raises, so the
  # caller's result is replaced by an error (2.7.1's WinError 32).
  windows || skip "Windows keeps a process's working folder from being removed"
  mkdir -p "$TEST_TMP/held/sub"
  printf 'x\n' > "$TEST_TMP/held/sub/body.txt"
  ( cd "$TEST_TMP/held" && python3 -I -c 'import subprocess, sys
subprocess.Popen([sys.executable, "-c", "import time; time.sleep(5)"], creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)' )
  run --separate-stderr python3 -I -X utf8 "$ER/scratchpad.py" remove "$TEST_TMP/held"
  [ "$status" -eq 0 ] || { echo "$output"; echo "$stderr"; false; }
  [[ "$stderr" == "note: could not remove "* ]] || { echo "$stderr"; false; }
  [ ! -e "$TEST_TMP/held/sub/body.txt" ] || false
  # The child sleeps 5 s; teardown can remove the folder once it lets go.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do rmdir "$TEST_TMP/held" 2>/dev/null && break; sleep 0.5; done
}

@test "removing a scratch folder that nothing holds leaves no note" {
  # Fails if the tolerant removal leaves the folder or reports a note on a clean removal.
  mkdir -p "$TEST_TMP/free/sub"
  printf 'x\n' > "$TEST_TMP/free/sub/a.txt"
  run --separate-stderr python3 -I -X utf8 "$ER/scratchpad.py" remove "$TEST_TMP/free"
  [ "$status" -eq 0 ] || false
  [ -z "$stderr" ] || { echo "$stderr"; false; }
  [ ! -e "$TEST_TMP/free" ] || false
}

@test "capture writes its bundle only into a private folder" {
  # Fails if capture.sh creates its output folder with the default mode, or writes into an
  # existing one others can read.
  windows && skip "POSIX modes; discovery's tests cover the Windows access list"
  mkdir -p "$TEST_TMP/repo" && cd "$TEST_TMP/repo" && git init -q -b main . \
    && git -c user.email=t@example.invalid -c user.name=T commit -q --allow-empty -m base
  printf 'x\n' > a.txt
  run bash "$ER/capture.sh" phase "$TEST_TMP/new-out" HEAD
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(stat -c %a "$TEST_TMP/new-out" 2>/dev/null || stat -f %Lp "$TEST_TMP/new-out")" = 700 ] || false
  mkdir -m 755 "$TEST_TMP/open-out"
  run bash "$ER/capture.sh" phase "$TEST_TMP/open-out" HEAD
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/open-out/bundle.txt" ] || false
}

@test "preflight keeps its temporary files inside the scratchpad" {
  # Fails if preflight makes its temporary folder anywhere but the scratchpad: the settings file
  # agy is handed lives there. (macOS mktemp falls back to /tmp when TMPDIR is missing, so an
  # unwritable TMPDIR alone does not catch it.)
  # agy answers in stream-json: a recorded one-turn stream whose response is "ready".
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > %q\ncat > /dev/null\ncat %q\n' \
    "$TEST_TMP/agy-args" "$ER/tests/fixtures/agy-stream/ready.ndjson" > "$TEST_TMP/bin/agy"
  chmod +x "$TEST_TMP/bin/agy"
  # deadline.py runs native programs only: a launcher that runs the script above.
  python3 -I -X utf8 "$ER/tests/helpers/native-fakes.py" "$TEST_TMP/native" agy >/dev/null
  if windows; then FAKE_BASH="$(cygpath -w "$(command -v bash)")"; export FAKE_BASH; fi
  FAKE_BIN="$TEST_TMP/bin" PATH="$TEST_TMP/native/bin:$PATH" TMPDIR="$TEST_TMP/no-such-temp" \
    run bash "$ER/preflight.sh" --scratchpad "$PAD" --gemini-model selected
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"gemini"*"READY"* ]] || { echo "$output"; false; }
  local pad="$PAD" settings
  if windows; then pad="$(cygpath -m "$PAD")"; fi
  settings="$(sed -n '/^--settings$/{n;p;}' "$TEST_TMP/agy-args")"
  [[ "$settings" == "$pad"/* ]] || { echo "settings at: $settings"; false; }
  local left; left="$(ls -A "$PAD")"
  # On a Windows desktop another process (a scanner, a child still exiting) can hold the folder
  # past the retries; it is then left with a note naming it, by design. In CI and anywhere else
  # it must be gone.
  if [ -n "$left" ] && windows && [ -z "${CI:-}" ]; then
    [ "$left" = "$(basename "$(dirname "$settings")")" ] || { echo "left: $left"; false; }
    local line noted=0
    while IFS= read -r line; do
      case "$line" in "note: could not remove $pad/$left: [WinError 32]"*) noted=1 ;; esac
    done <<< "$output"
    [ "$noted" = 1 ] || { echo "$output"; false; }
  else
    [ -z "$left" ] || { echo "$left"; false; }
  fi
}

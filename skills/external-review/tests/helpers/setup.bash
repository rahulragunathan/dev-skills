# Shared fixture for the capture suite.
#
# Every test gets its own throwaway git repo plus an "outside" directory that
# sits beyond the repo root. The outside directory is what a symlink escape
# would reach, so its contents are the canary: if SECRET-CANARY ever appears in
# a bundle, capture let something out that it should have withheld.

setup_capture_env() {
  # Under TMPDIR when set, which macOS mktemp -d ignores, so a test can run on another filesystem.
  export TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}"/er-test.XXXXXX)"
  export OUTSIDE="$TEST_TMP/outside"
  export REPO="$TEST_TMP/repo"
  export OUT="$TEST_TMP/out"
  mkdir -p "$OUTSIDE" "$REPO"
  printf 'SECRET-CANARY\n' > "$OUTSIDE/secret.txt"

  local here; here="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
  export CAPTURE="$(dirname "$here")/capture.sh"
  # capture.sh writes only into a private folder; Git Bash cannot apply mkdir -m on Windows.
  python3 -I -X utf8 "$(dirname "$here")/scratchpad.py" ensure "$OUT" || return 1

  cd "$REPO" || return 1
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name  Test
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*)
    # Git Bash's ln -s copies unless told otherwise, and the copy carries the canary: make real
    # links, which git stages as links, and allow paths past 260 characters.
    export MSYS=winsymlinks:nativestrict
    git config core.symlinks true
    git config core.longpaths true ;;
  esac
  printf 'hello\n' > kept.txt
  git add -A && git commit -qm base
}

teardown_capture_env() {
  cd / || true
  [ -n "${TEST_TMP:-}" ] && chmod -R u+w "$TEST_TMP" 2>/dev/null
  [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"
}

# require_symlinks: skip the test unless this account can make a real symlink. On Windows that
# takes Developer Mode or the symlink privilege: GitHub's runners have it, most accounts do not.
# In CI the link tests must run, so there a failed probe fails the test instead of skipping it.
require_symlinks() {
  local target="$TEST_TMP/.link-probe-target" probe="$TEST_TMP/.link-probe" made=1
  : > "$target"
  ln -s "$target" "$probe" 2>/dev/null && [ -L "$probe" ] || made=0
  rm -f "$probe" "$target"
  [ "$made" = 1 ] && return 0
  [ -z "${CI:-}" ] || { echo "CI cannot create symlinks; the link tests would not run"; return 1; }
  skip "this account cannot create symlinks (on Windows, turn on Developer Mode)"
}

# make_unreadable FILE / make_readable FILE: chmod 000 does not stop a read on Windows; a deny
# entry for this account does.
make_unreadable() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 icacls "$(cygpath -w "$1")" /deny "$(whoami_sid):(R)" >/dev/null ;;
    *) chmod 000 "$1" ;;
  esac
}
make_readable() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 icacls "$(cygpath -w "$1")" /remove:d "$(whoami_sid)" >/dev/null ;;
    *) chmod 644 "$1" ;;
  esac
}
whoami_sid() {
  printf '*%s' "$(MSYS_NO_PATHCONV=1 "$(cygpath -u "$SYSTEMROOT")/System32/whoami.exe" /user /fo csv /nh \
    | cut -d, -f2 | tr -d '"\r')"
}

# Count NUL-delimited records in a file.
nulcount() { tr -cd '\0' < "$1" | wc -c | tr -d ' '; }

# True when the withheld list names $1 with reason substring $2.
withheld_for() {
  tr '\0' '\n' < "$OUT/withheld.txt" | grep -qF "$1" && \
  tr '\0' '\n' < "$OUT/withheld.txt" | grep -F "$1" | grep -qF "$2"
}

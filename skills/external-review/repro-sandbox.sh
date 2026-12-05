#!/bin/sh
# Run synthetic reviewer steps with the fixture as their only writable host directory.
set -eu
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;; esac
if [ "$#" -lt 3 ] || [ "$2" != -- ]; then
  echo 'Usage: repro-sandbox.sh FIXTURE -- CMD [ARG...]' >&2
  exit 2
fi
fixture=$(CDPATH= cd -P -- "$1" && pwd -P)
[ "$fixture" != / ] || { echo 'Use a disposable fixture directory' >&2; exit 2; }
shift 2
cd "$fixture"

unavailable() {
  echo 'NO SANDBOX — verify by reading' >&2
  exit 3
}

case "$(uname -s)" in
  # Git Bash: Docker's volume syntax and user mapping do not hold, and there is no other sandbox.
  MINGW*|MSYS*|CYGWIN*) unavailable ;;
  Darwin)
    sandbox=$(command -v sandbox-exec) || unavailable
    profile='(version 1)
      (deny default)
      (allow process-fork process-exec sysctl-read)
      ; dyld and getcwd stat every path they walk; metadata exposes no file contents.
      (allow file-read-metadata)
      (allow file-read* (literal "/") (subpath (param "FIXTURE"))
        (subpath "/usr") (subpath "/bin") (subpath "/System")
        (subpath "/Library") (subpath "/opt/homebrew") (subpath "/private/etc")
        (subpath "/private/var/select") (literal "/dev/null") (literal "/dev/urandom"))
      (allow file-write* (subpath (param "FIXTURE")))
      (allow file-write-data (literal "/dev/null"))'
    run_confined() {
      /usr/bin/env -i HOME="$fixture" TMPDIR="$fixture" PATH=/usr/bin:/bin:/opt/homebrew/bin \
        "$sandbox" -D "FIXTURE=$fixture" -p "$profile" -- "$@" </dev/null
    }
    run_confined /usr/bin/true || unavailable
    run_confined "$@"
    ;;
  *)
    command -v docker >/dev/null || unavailable
    # Docker's volume syntax treats a colon as the start of another field.
    case "$fixture" in *:*) echo 'Use a fixture path without a colon' >&2; exit 2 ;; esac
    run_confined() {
      docker run --rm --pull=never --network none --read-only --cap-drop=ALL \
        --security-opt=no-new-privileges --user "$(id -u):$(id -g)" \
        --volume "$fixture:$fixture:rw" --workdir "$fixture" \
        --env HOME="$fixture" --env TMPDIR="$fixture" python:3-alpine "$@"
    }
    run_confined true || unavailable
    run_confined "$@"
    ;;
esac

#!/usr/bin/env bash
# red-check.sh — Run one test against the base commit, in a throwaway worktree, to show it goes red there.
#
#   bash red-check.sh --base VALUE --test-file VALUE --test-path VALUE --test VALUE [--python PATH]
#
# --python is the interpreter that runs pytest; by default the project's .venv/bin/python, or
# .venv/Scripts/python.exe where only that exists, as in a Windows venv.
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when pytest exits 1 (an assertion red: check the named assertion); 1 otherwise. 64 on usage.

set -euo pipefail

usage() { echo "usage: red-check.sh --base VALUE --test-file VALUE --test-path VALUE --test VALUE [--python PATH]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
BASE="" TEST_FILE="" TEST_PATH="" TEST="" PY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) val "${2-}"; BASE="$2"; shift 2 ;;
    --test-file) val "${2-}"; TEST_FILE="$2"; shift 2 ;;
    --test-path) val "${2-}"; TEST_PATH="$2"; shift 2 ;;
    --test) val "${2-}"; TEST="$2"; shift 2 ;;
    --python) val "${2-}"; PY="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$BASE" ] && [ -n "$TEST_FILE" ] && [ -n "$TEST_PATH" ] && [ -n "$TEST" ] || usage
# The copy goes inside the audit tree: a relative path with no `..`, and (checked below) no
# symlink at the base on the way to it.
# It names the file itself: no trailing slash, no `.`, no newline.
case "$TEST_PATH" in /*|.|./|..|../*|*/..|*/../*|*/|*"
"*) echo "--test-path must name a file inside the repository: $TEST_PATH"; exit 64 ;; esac
if [ -z "$PY" ]; then   # a Windows venv keeps its interpreter in Scripts
  PY="$PWD/.venv/bin/python"
  if [ ! -e "$PY" ] && [ -e "$PWD/.venv/Scripts/python.exe" ]; then
    PY="$PWD/.venv/Scripts/python.exe"
  fi
fi
case "$PY" in /*) ;; */*) PY="$PWD/$PY" ;; esac   # a relative path, not a bare name on PATH: the test runs from the audit tree

WT="$(mktemp -d)"
cleanup_worktree() {
  rc=$?
  trap - EXIT INT TERM
  if [ -d "$WT/audit" ]; then
    git worktree remove --force "$WT/audit" || { echo "WORKTREE CLEANUP FAILED: $WT"; exit 1; }
  fi
  rmdir "$WT" || { echo "AUDIT DIRECTORY RETAINED: $WT"; exit 1; }
  exit "$rc"
}
trap cleanup_worktree EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
git worktree add --detach "$WT/audit" "$BASE"
part="$WT/audit"
IFS=/ read -r -a parts <<< "$TEST_PATH"
for c in "${parts[@]}"; do
  part="$part/$c"
  [ ! -L "$part" ] || { echo "--test-path passes through a symlink at the base: ${part#"$WT/audit/"}"; exit 1; }
done
[ ! -d "$WT/audit/$TEST_PATH" ] || { echo "--test-path names a folder at the base: $TEST_PATH"; exit 1; }
mkdir -p -- "$WT/audit/$(dirname -- "$TEST_PATH")"
cp -p -- "$TEST_FILE" "$WT/audit/$TEST_PATH"
rc=0
( cd "$WT/audit" && "$PY" -m pytest "$TEST" -x ) || rc=$?
[ "$rc" -eq 1 ] || { echo "NOT AN ASSERTION RED — pytest exit $rc; inspect the output"; exit 1; }
echo "EXIT 1 — verify the named assertion in the output before certifying"

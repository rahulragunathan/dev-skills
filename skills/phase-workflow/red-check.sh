#!/usr/bin/env bash
# red-check.sh — Run one test against the base commit, in a throwaway worktree, to show it goes red there.
#
#   bash red-check.sh --base VALUE --test-file VALUE --test-path VALUE --test VALUE [--python PATH]
#
# --python is the interpreter that runs pytest; by default the project's .venv/bin/python.
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when pytest exits 1 (an assertion red: check the named assertion); 1 otherwise. 64 on usage.

set -euo pipefail

usage() { echo "usage: red-check.sh --base VALUE --test-file VALUE --test-path VALUE --test VALUE [--python PATH]" >&2; exit 64; }
BASE="" TEST_FILE="" TEST_PATH="" TEST="" PY="$PWD/.venv/bin/python"
while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE="${2:-}"; shift 2 || usage ;;
    --test-file) TEST_FILE="${2:-}"; shift 2 || usage ;;
    --test-path) TEST_PATH="${2:-}"; shift 2 || usage ;;
    --test) TEST="${2:-}"; shift 2 || usage ;;
    --python) PY="${2:-}"; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$BASE" ] && [ -n "$TEST_FILE" ] && [ -n "$TEST_PATH" ] && [ -n "$TEST" ] || usage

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
mkdir -p "$WT/audit/$(dirname "$TEST_PATH")"
cp -p "$TEST_FILE" "$WT/audit/$TEST_PATH"
rc=0
( cd "$WT/audit" && "$PY" -m pytest "$TEST" -x ) || rc=$?
[ "$rc" -eq 1 ] || { echo "NOT AN ASSERTION RED — pytest exit $rc; inspect the output"; exit 1; }
echo "EXIT 1 — verify the named assertion in the output before certifying"

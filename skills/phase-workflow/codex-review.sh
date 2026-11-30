#!/usr/bin/env bash
# codex-review.sh — §3 step 2's correctness pass in Codex: `codex review` of the phase's commits.
#
#   bash codex-review.sh --base SHA --head SHA --model SLUG:EFFORT --out FILE
#
# Run from the repository. It checks out HEAD into a shared clone in a temporary folder, so the
# review reads only committed, tracked files at that commit and never the working tree, and runs
# `codex review --base` there in Codex's read-only sandbox. A clone, not a worktree: a worktree
# writes into .git, which the sandbox a Codex session runs its commands in keeps read-only. The
# clone is removed afterwards.
# The answer goes to FILE and Codex's log beside it: FILE's .txt becomes .log, or .log is added.
#
# Exit 0 when Codex exited 0 with a non-empty answer; 1 when the pass failed (FILE is then not
# written) or a commit does not resolve; 64 on usage.

set -uo pipefail

usage() { echo "usage: codex-review.sh --base SHA --head SHA --model SLUG:EFFORT --out FILE" >&2; exit 64; }
BASE="" HEAD_SHA="" MODEL="" OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) BASE="${2:-}"; shift 2 || usage ;;
    --head) HEAD_SHA="${2:-}"; shift 2 || usage ;;
    --model) MODEL="${2:-}"; shift 2 || usage ;;
    --out) OUT="${2:-}"; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$BASE" ] && [ -n "$HEAD_SHA" ] && [ -n "$OUT" ] || usage
case "$MODEL" in ?*:?*) ;; *) usage ;; esac
slug="${MODEL%%:*}" effort="${MODEL#*:}"

TOP="$(git rev-parse --show-toplevel)" || { echo "NOT A GIT REPOSITORY — stop"; exit 1; }
for c in "$BASE" "$HEAD_SHA"; do
  git rev-parse --verify --quiet "$c^{commit}" >/dev/null || { echo "NOT A COMMIT: $c — stop"; exit 1; }
done
case "${OUT##*/}" in *.txt) LOG="${OUT%.txt}.log" ;; *) LOG="$OUT.log" ;; esac
PART="$OUT.part"
rm -f -- "$OUT" "$PART" "$LOG"   # never inherit a previous attempt's answer

WT="$(mktemp -d "${TMPDIR:-/tmp}/codex-review.XXXXXX")" || exit 1
cleanup() { rm -rf -- "$WT" || echo "REVIEW TREE RETAINED: $WT"; }
trap cleanup EXIT
# --shared reads the repository's objects in place, so any commit in it can be checked out.
git clone --quiet --shared --no-checkout -- "$TOP" "$WT/tree" \
  && git -C "$WT/tree" checkout --quiet --detach "$HEAD_SHA" \
  || { echo "CANNOT CHECK OUT $HEAD_SHA — stop"; exit 1; }

rc=0
( cd "$WT/tree" && codex review --base "$BASE" -c sandbox_mode='"read-only"' \
    -c "model=\"$slug\"" -c "model_reasoning_effort=\"$effort\"" ) > "$PART" 2> "$LOG" < /dev/null || rc=$?
if [ "$rc" = 0 ] && [ -s "$PART" ]; then
  mv -- "$PART" "$OUT"
  echo "REVIEWED $BASE..$HEAD_SHA with $slug:$effort -> $OUT"
  exit 0
fi
rm -f -- "$PART"
if [ "$rc" = 0 ]; then why="empty answer"; else why="see the log"; fi
echo "FAILED — codex review exit $rc, $why: $LOG"
exit 1

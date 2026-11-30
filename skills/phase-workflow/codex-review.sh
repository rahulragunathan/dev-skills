#!/usr/bin/env bash
# codex-review.sh — §3 step 2's correctness pass in Codex: `codex review` of the phase's commits.
#
#   bash codex-review.sh --base SHA --head SHA --model SLUG:EFFORT --out FILE
#
# Run from the repository. It resolves both commits there, checks --head out into a shared clone
# in a temporary folder, and runs `codex review --base` in that clone, in Codex's read-only
# sandbox. The review starts from the committed files at that commit, never the working tree;
# the clone's history and the rest of the machine stay readable, so this is a scope, not a read
# boundary. No hooks run, and symlinks are checked out as plain files. A clone, not a worktree:
# a worktree writes into .git, which the sandbox a Codex session runs its commands in keeps
# read-only. The clone is removed afterwards.
# The answer goes to FILE and Codex's log beside it: FILE's .txt becomes .log, or .log is added.
#
# Exit 0 when Codex exited 0 with an answer that is not blank; 1 when the pass failed (FILE is
# then absent) or a commit does not resolve; 64 on usage.

set -uo pipefail

usage() { echo "usage: codex-review.sh --base SHA --head SHA --model SLUG:EFFORT --out FILE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
BASE="" HEAD_SHA="" MODEL="" OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) val "${2-}"; BASE="$2"; shift 2 ;;
    --head) val "${2-}"; HEAD_SHA="$2"; shift 2 ;;
    --model) val "${2-}"; MODEL="$2"; shift 2 ;;
    --out) val "${2-}"; OUT="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$BASE" ] && [ -n "$HEAD_SHA" ] && [ -n "$OUT" ] || usage
case "$MODEL" in ?*:?*) ;; *) usage ;; esac
slug="${MODEL%%:*}" effort="${MODEL#*:}"
# Both go into Codex's TOML config as quoted strings, so only plain model and effort names pass.
case "$slug$effort" in *[!A-Za-z0-9._-]*) usage ;; esac

case "${OUT##*/}" in *.txt) LOG="${OUT%.txt}.log" ;; *) LOG="$OUT.log" ;; esac
PART="$OUT.part"
[ ! -d "$OUT" ] || { echo "--out is a folder: $OUT — stop"; exit 1; }
# Clear the previous attempt first, so no early stop leaves its answer under this name.
rm -f -- "$OUT" "$PART" "$LOG" || { echo "CANNOT CLEAR $OUT — stop"; exit 1; }

TOP="$(git rev-parse --show-toplevel)" || { echo "NOT A GIT REPOSITORY — stop"; exit 1; }
# Resolve each commit once, here: a name such as HEAD~1 or origin/main means something else in the clone.
BASE_SHA="$(git rev-parse --verify --quiet "$BASE^{commit}")" || { echo "NOT A COMMIT: $BASE — stop"; exit 1; }
HEAD_REF="$HEAD_SHA"
HEAD_SHA="$(git rev-parse --verify --quiet "$HEAD_REF^{commit}")" || { echo "NOT A COMMIT: $HEAD_REF — stop"; exit 1; }

WT="$(mktemp -d "${TMPDIR:-/tmp}/codex-review.XXXXXX")" || exit 1
cleanup() { rm -f -- "$PART"; rm -rf -- "$WT" || echo "REVIEW TREE RETAINED: $WT"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# --shared reads the repository's objects in place, so any commit in it can be checked out.
# The clone and checkout ignore the user's and the system's git config, so no template hook,
# hooksPath or filter driver runs; the files are the commit's, with only git's built-in attribute
# conversions applied. The clone's own config
# turns hooks off and checks symlinks out as plain files, for codex's git calls too.
# GIT_CONFIG_PARAMETERS and GIT_CONFIG_COUNT outrank every config file, so they go too.
git_isolated() {
  env -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git "$@"
}
git_isolated clone --quiet --shared --no-checkout --template= \
    -c core.hooksPath=/dev/null -c core.symlinks=false -- "$TOP" "$WT/tree" \
  && git_isolated -C "$WT/tree" -c core.hooksPath=/dev/null -c core.symlinks=false checkout --quiet --detach "$HEAD_SHA" \
  || { echo "CANNOT CHECK OUT $HEAD_SHA — stop"; exit 1; }

rc=0
# The reviewer's own git calls get the same isolation as the checkout.
( cd "$WT/tree" && unset GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT \
    && export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 && codex review --base "$BASE_SHA" -c sandbox_mode='"read-only"' \
    -c "model=\"$slug\"" -c "model_reasoning_effort=\"$effort\"" ) > "$PART" 2> "$LOG" < /dev/null || rc=$?
# A completed pass has an answer: some text that is not whitespace.
if [ "$rc" = 0 ] && grep -q '[^[:space:]]' "$PART" 2>/dev/null; then
  { [ ! -d "$OUT" ] && mv -- "$PART" "$OUT" && [ -f "$OUT" ]; } || { echo "CANNOT WRITE $OUT — stop"; exit 1; }
  echo "REVIEWED $BASE_SHA..$HEAD_SHA with $slug:$effort -> $OUT"
  exit 0
fi
if [ "$rc" = 0 ]; then why="empty answer"; else why="see the log"; fi
echo "FAILED — codex review exit $rc, $why: $LOG"
exit 1

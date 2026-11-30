#!/usr/bin/env bash
# first-push.sh — Publish the new phase branch once its committed record names it.
#
#   bash first-push.sh --phase-branch VALUE --default-branch VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when pushed; 1 when the branch or its record is not ready, with a reason line. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: first-push.sh --phase-branch VALUE --default-branch VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
PHASE_BRANCH="" DEFAULT_BRANCH=""
while [ $# -gt 0 ]; do
  case "$1" in
    --phase-branch) val "${2-}"; PHASE_BRANCH="$2"; shift 2 ;;
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$PHASE_BRANCH" ] && [ -n "$DEFAULT_BRANCH" ] || usage

[ "$(git symbolic-ref --quiet --short HEAD)" = "$PHASE_BRANCH" ] || { echo "WRONG BRANCH — stop"; exit 1; }
# The record is committed, its first table names this branch, and the branch changed it since
# it forked: a reused branch name must not inherit an old phase's record.
HEAD_SHA="$(git rev-parse --verify "refs/heads/$PHASE_BRANCH^{commit}")"
RECORDED="$(git show "${HEAD_SHA}:docs/PHASE_RECORD.md" \
  | python3 -I "$here/phase-record.py" get PHASE_BRANCH)" || RECORDED=""
FORK="$(git merge-base "refs/remotes/origin/$DEFAULT_BRANCH" "$HEAD_SHA")" || { echo "NO FORK POINT — stop"; exit 1; }
CHANGED=0; git diff --quiet "$FORK" "$HEAD_SHA" -- docs/PHASE_RECORD.md || CHANGED=$?   # 1 differs; more is an error
git diff --quiet "$HEAD_SHA" -- docs/PHASE_RECORD.md && [ "$RECORDED" = "$PHASE_BRANCH" ] && [ "$CHANGED" -eq 1 ] \
  || { echo "PHASE RECORD NOT COMMITTED ON $PHASE_BRANCH — stop"; exit 1; }
git push --force-with-lease="refs/heads/${PHASE_BRANCH}:" origin "${HEAD_SHA}:refs/heads/$PHASE_BRANCH"
git branch --set-upstream-to="origin/$PHASE_BRANCH" "$PHASE_BRANCH"

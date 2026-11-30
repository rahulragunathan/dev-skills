#!/usr/bin/env bash
# return-to-default.sh — Switch to the default branch, fast-forwarded to origin, so prune can
# delete the phase branch.
#
#   bash return-to-default.sh --default-branch VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when on the fast-forwarded default branch; 1 otherwise. 64 on usage.

set -euo pipefail

usage() { echo "usage: return-to-default.sh --default-branch VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DEFAULT_BRANCH=""
while [ $# -gt 0 ]; do
  case "$1" in
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DEFAULT_BRANCH" ] || usage

git fetch origin "+refs/heads/${DEFAULT_BRANCH}:refs/remotes/origin/${DEFAULT_BRANCH}"
git switch "$DEFAULT_BRANCH"
git merge --ff-only "refs/remotes/origin/$DEFAULT_BRANCH"

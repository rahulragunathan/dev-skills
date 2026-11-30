#!/usr/bin/env bash
# prune.sh — Delete local branches whose upstream is gone and that the default branch contains.
#
#   bash prune.sh --default-branch VALUE [--approved-sha VALUE]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when nothing was retained; 1 after listing each retained branch. 64 on usage.

set -euo pipefail

usage() { echo "usage: prune.sh --default-branch VALUE [--approved-sha VALUE]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
DEFAULT_BRANCH="" APPROVED_SHA=""
while [ $# -gt 0 ]; do
  case "$1" in
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    --approved-sha) val "${2-}"; APPROVED_SHA="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$DEFAULT_BRANCH" ] || usage

git fetch --prune origin
BRANCHES="$(git for-each-ref --format='%(refname:lstrip=2) %(objectname) %(upstream:track)' refs/heads/)"
CURRENT="$(git symbolic-ref --quiet HEAD || true)"
WORKTREES="$(git worktree list --porcelain)"
DEFAULT_SHA="$(git rev-parse --verify "refs/remotes/origin/$DEFAULT_BRANCH^{commit}")"
RETAINED=""
CONSIDERED=""
while read -r b sha track; do
  [ "$track" = "[gone]" ] && [ "refs/heads/$b" != "$CURRENT" ] || continue
  CONSIDERED=yes
  if grep -Fxq "branch refs/heads/$b" <<< "$WORKTREES"; then
    echo "RETAINED — $b is checked out in another worktree"
  elif [ "$sha" = "${APPROVED_SHA:-}" ] || git merge-base --is-ancestor "$sha" "$DEFAULT_SHA"; then
    if git update-ref -d "refs/heads/$b" "$sha"; then
      # update-ref keeps the tracking config; a later branch of this name would start [gone].
      git config --remove-section "branch.$b" 2>/dev/null || true
      continue
    fi
    echo "RETAINED — $b could not be deleted"
  else
    echo "RETAINED — $b holds commits absent from $DEFAULT_BRANCH"
  fi
  RETAINED=yes
done <<< "$BRANCHES"
[ -n "$CONSIDERED" ] || echo "Nothing to clean up."
[ -z "$RETAINED" ] || exit 1

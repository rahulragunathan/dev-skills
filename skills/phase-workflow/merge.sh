#!/usr/bin/env bash
# merge.sh — Merge the approved head with the recorded method, and report whether it merged.
#
#   bash merge.sh --merge-method VALUE --approved-sha VALUE --pr VALUE --repo VALUE --phase-branch VALUE --default-branch VALUE [--host github|azure] [--repo-id GUID]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when merged; 1 when queued, pending or refused, with a reason line. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: merge.sh --merge-method VALUE --approved-sha VALUE --pr VALUE --repo VALUE --phase-branch VALUE --default-branch VALUE [--host github|azure] [--repo-id GUID]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
MERGE_METHOD="" APPROVED_SHA="" PR="" REPO="" PHASE_BRANCH="" DEFAULT_BRANCH="" HOST=github REPO_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --merge-method) val "${2-}"; MERGE_METHOD="$2"; shift 2 ;;
    --approved-sha) val "${2-}"; APPROVED_SHA="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --phase-branch) val "${2-}"; PHASE_BRANCH="$2"; shift 2 ;;
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; HOST="${2:-github}"; shift 2 ;;   # empty in an older record
    --repo-id) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; REPO_ID="$2"; shift 2 ;;   # empty on GitHub
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$MERGE_METHOD" ] && [ -n "$APPROVED_SHA" ] && [ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$PHASE_BRANCH" ] && [ -n "$DEFAULT_BRANCH" ] || usage

# Host calls go through repo_manager.py, beside this script, so the steps read the same on
# GitHub and Azure DevOps. --repo-id goes every time, empty on GitHub: bash 3.2 keeps
# ${REPO_ID:+--repo-id "$REPO_ID"} as one word.
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@" --host "$HOST" --repo "$REPO" --repo-id "$REPO_ID"; }

case "$MERGE_METHOD" in squash|rebase|merge) ;; *) echo "MERGE METHOD UNKNOWN — stop"; exit 1 ;; esac
CURRENT_SHA="$(rmgr pr-view --pr "$PR" --fields headRefOid)"
[ "$CURRENT_SHA" = "$APPROVED_SHA" ] || { echo "SIGN-OFF INVALID — PR HEAD CHANGED"; exit 1; }
PR_IDENTITY="$(rmgr pr-view --pr "$PR" --fields state,isCrossRepository,headRefName,baseRefName)"
[ "$PR_IDENTITY" = "$(printf 'OPEN\tfalse\t%s\t%s' "$PHASE_BRANCH" "$DEFAULT_BRANCH")" ] \
  || { echo "PR IDENTITY CHANGED — return to the gate"; exit 1; }
# The merge is pinned to the approved head; the outcome is read back whatever the merge
# command returned, since a queued or auto-merged PR is not an error.
OUTCOME="$(rmgr pr-merge --pr "$PR" --method "$MERGE_METHOD" --approved-sha "$APPROVED_SHA" --base "$DEFAULT_BRANCH")"
IFS=$'\t' read -r STATE CURRENT_SHA PENDING MERGE_RC <<< "$OUTCOME"
[ "$CURRENT_SHA" = "$APPROVED_SHA" ] || { echo "SIGN-OFF INVALID — PR HEAD CHANGED"; exit 1; }
case "$STATE" in
  MERGED) echo "MERGED — continue to tag verification" ;;
  OPEN)
    case "$PENDING" in
      queued) echo "QUEUED — wait for completion; resume at step 2, do not tag" ;;
      auto) echo "PENDING — auto-merge awaits requirements; resume at step 2, do not tag" ;;
      policy) echo "PENDING — a branch policy has not passed (named above); rerun once it clears, do not tag" ;;
      completing) echo "PENDING — Azure DevOps is completing the merge; resume at step 2, do not tag" ;;
      *) echo "MERGE NOT CONFIRMED — command exit $MERGE_RC; inspect checks, reviews and queue status" ;;
    esac
    exit 1 ;;
  *) echo "NOT MERGED — state $STATE; stop"; exit 1 ;;
esac

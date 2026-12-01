#!/usr/bin/env bash
# branch-cleanup.sh — Delete the merged remote phase branch, only while it still points at the
# approved head.
#
#   bash branch-cleanup.sh --pr VALUE --repo VALUE --approved-sha VALUE --phase-branch VALUE --default-branch VALUE --origin-url VALUE --origin-push-url VALUE [--host github|azure] [--repo-id GUID]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when deleted or already gone; 1 when the merge is not confirmed or the branch moved. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: branch-cleanup.sh --pr VALUE --repo VALUE --approved-sha VALUE --phase-branch VALUE --default-branch VALUE --origin-url VALUE --origin-push-url VALUE [--host github|azure] [--repo-id GUID]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
PR="" REPO="" APPROVED_SHA="" PHASE_BRANCH="" DEFAULT_BRANCH="" ORIGIN_URL="" ORIGIN_PUSH_URL="" HOST=github REPO_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --approved-sha) val "${2-}"; APPROVED_SHA="$2"; shift 2 ;;
    --phase-branch) val "${2-}"; PHASE_BRANCH="$2"; shift 2 ;;
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    --origin-url) val "${2-}"; ORIGIN_URL="$2"; shift 2 ;;
    --origin-push-url) val "${2-}"; ORIGIN_PUSH_URL="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; HOST="${2:-github}"; shift 2 ;;   # empty in an older record
    --repo-id) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; REPO_ID="$2"; shift 2 ;;   # empty on GitHub
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$APPROVED_SHA" ] && [ -n "$PHASE_BRANCH" ] && [ -n "$DEFAULT_BRANCH" ] && [ -n "$ORIGIN_URL" ] && [ -n "$ORIGIN_PUSH_URL" ] || usage

# Host calls go through repo_manager.py, beside this script, so the steps read the same on
# GitHub and Azure DevOps. --repo-id goes every time, empty on GitHub: bash 3.2 keeps
# ${REPO_ID:+--repo-id "$REPO_ID"} as one word.
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@" --host "$HOST" --repo "$REPO" --repo-id "$REPO_ID"; }

IFS=$'\t' read -r STATE MERGED_HEAD <<< "$(rmgr pr-view --pr "$PR" --fields state,headRefOid)"
[ "$STATE" = MERGED ] || MERGED_HEAD=""
[ "$MERGED_HEAD" = "$APPROVED_SHA" ] || { echo "APPROVED MERGE NOT CONFIRMED — retain branch"; exit 1; }
[ "$PHASE_BRANCH" != "$DEFAULT_BRANCH" ] || { echo "REFUSE DEFAULT BRANCH DELETION"; exit 1; }
REMOTE_HEAD="$(git ls-remote --heads origin "refs/heads/$PHASE_BRANCH" | cut -f1)"
if [ -n "$REMOTE_HEAD" ]; then
  [ "$REMOTE_HEAD" = "$APPROVED_SHA" ] || { echo "BRANCH ADVANCED — retain it"; exit 1; }
  bash "$here/publish-release.sh" \
    --check-origin "$ORIGIN_URL" "$ORIGIN_PUSH_URL"
  git push --force-with-lease="refs/heads/$PHASE_BRANCH:$APPROVED_SHA" origin ":refs/heads/$PHASE_BRANCH"
fi

#!/usr/bin/env bash
# gate.sh — Check local, origin and PR agree at the inspected head, mark the PR ready, and print the gate SHA.
#
#   bash gate.sh --phase-branch VALUE --inspected VALUE --origin-url VALUE --origin-push-url VALUE --repo VALUE --default-branch VALUE --pr VALUE [--host github|azure] [--repo-id GUID]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 at a ready PR (it prints `Gate SHA: <sha>` and the phase commits); 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: gate.sh --phase-branch VALUE --inspected VALUE --origin-url VALUE --origin-push-url VALUE --repo VALUE --default-branch VALUE --pr VALUE [--host github|azure] [--repo-id GUID]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
PHASE_BRANCH="" INSPECTED="" ORIGIN_URL="" ORIGIN_PUSH_URL="" REPO="" DEFAULT_BRANCH="" PR="" HOST=github REPO_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --phase-branch) val "${2-}"; PHASE_BRANCH="$2"; shift 2 ;;
    --inspected) val "${2-}"; INSPECTED="$2"; shift 2 ;;
    --origin-url) val "${2-}"; ORIGIN_URL="$2"; shift 2 ;;
    --origin-push-url) val "${2-}"; ORIGIN_PUSH_URL="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --default-branch) val "${2-}"; DEFAULT_BRANCH="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; HOST="${2:-github}"; shift 2 ;;   # empty in an older record
    --repo-id) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; REPO_ID="$2"; shift 2 ;;   # empty on GitHub
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$PHASE_BRANCH" ] && [ -n "$INSPECTED" ] && [ -n "$ORIGIN_URL" ] && [ -n "$ORIGIN_PUSH_URL" ] && [ -n "$REPO" ] && [ -n "$DEFAULT_BRANCH" ] && [ -n "$PR" ] || usage

# Host calls go through repo_manager.py, beside this script, so the steps read the same on
# GitHub and Azure DevOps. --repo-id goes every time, empty on GitHub: bash 3.2 keeps
# ${REPO_ID:+--repo-id "$REPO_ID"} as one word.
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@" --host "$HOST" --repo "$REPO" --repo-id "$REPO_ID"; }

TREE_STATE="$(git status --porcelain=v1 --untracked-files=all)"
[ -z "$TREE_STATE" ] || { echo "UNCOMMITTED WORK — commit it before the gate"; exit 1; }
BRANCH="$(git symbolic-ref --quiet --short HEAD)"
[ "$BRANCH" = "$PHASE_BRANCH" ] || { echo "WRONG BRANCH — stop"; exit 1; }
LOCAL_SHA="$(git rev-parse --verify HEAD)"
[ "$LOCAL_SHA" = "$INSPECTED" ] || { echo "HEAD MOVED SINCE THE POST-REVIEW CHECK — run it again"; exit 1; }
bash "$here/publish-release.sh" \
  --check-origin "$ORIGIN_URL" "$ORIGIN_PUSH_URL"
[ "$(rmgr repo-identity)" = "$REPO" ] \
  && [ "$(rmgr default-branch)" = "$DEFAULT_BRANCH" ] \
  || { echo "REPOSITORY OR BASE CHANGED — stop"; exit 1; }
REMOTE_SHA="$(git ls-remote --exit-code --heads origin "refs/heads/$PHASE_BRANCH" | cut -f1)"
PR_SHA="$(rmgr pr-view --pr "$PR" --fields headRefOid)"
[ "$LOCAL_SHA" = "$REMOTE_SHA" ] && [ "$LOCAL_SHA" = "$PR_SHA" ] \
  || { echo "HEAD MISMATCH — local, origin and PR must agree"; exit 1; }
PR_IDENTITY="$(rmgr pr-view --pr "$PR" --fields state,isCrossRepository,headRefName,baseRefName)"
[ "$PR_IDENTITY" = "$(printf 'OPEN\tfalse\t%s\t%s' "$PHASE_BRANCH" "$DEFAULT_BRANCH")" ] \
  || { echo "WRONG PR STATE, REPOSITORY OR BRANCH — stop"; exit 1; }
PHASE_COMMITS="$(git log --oneline "refs/remotes/origin/$DEFAULT_BRANCH".."$LOCAL_SHA")"
[ -n "$PHASE_COMMITS" ] || { echo "NO PHASE COMMITS — stop"; exit 1; }
DRAFT="$(rmgr pr-view --pr "$PR" --fields isDraft)"
case "$DRAFT" in
  true) rmgr pr-ready --pr "$PR" || { echo "PR READY FAILED — stop"; exit 1; } ;;
  false) ;;
  *) echo "UNKNOWN DRAFT STATE — stop"; exit 1 ;;
esac
IFS=$'\t' read -r READY_STATE READY_DRAFT READY_SHA <<< "$(rmgr pr-view --pr "$PR" --fields state,isDraft,headRefOid)"
[ "$READY_STATE" = OPEN ] && [ "$READY_DRAFT" = false ] || READY_SHA=""
[ "$READY_SHA" = "$LOCAL_SHA" ] || { echo "PR NOT READY AT GATE SHA — stop"; exit 1; }
GATE_SHA="$LOCAL_SHA"
printf 'Local: %s\nOrigin: %s\nPR: %s\nGate SHA: %s\n' "$LOCAL_SHA" "$REMOTE_SHA" "$PR_SHA" "$GATE_SHA"
printf '%s\n' "$PHASE_COMMITS"

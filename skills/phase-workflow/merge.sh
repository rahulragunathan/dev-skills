#!/usr/bin/env bash
# merge.sh — Merge the approved head with the recorded method, and report whether it merged.
#
#   bash merge.sh --merge-method VALUE --approved-sha VALUE --pr VALUE --repo VALUE --phase-branch VALUE --default-branch VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when merged; 1 when queued, pending or refused, with a reason line. 64 on usage.

set -euo pipefail

usage() { echo "usage: merge.sh --merge-method VALUE --approved-sha VALUE --pr VALUE --repo VALUE --phase-branch VALUE --default-branch VALUE" >&2; exit 64; }
MERGE_METHOD="" APPROVED_SHA="" PR="" REPO="" PHASE_BRANCH="" DEFAULT_BRANCH=""
while [ $# -gt 0 ]; do
  case "$1" in
    --merge-method) MERGE_METHOD="${2:-}"; shift 2 || usage ;;
    --approved-sha) APPROVED_SHA="${2:-}"; shift 2 || usage ;;
    --pr) PR="${2:-}"; shift 2 || usage ;;
    --repo) REPO="${2:-}"; shift 2 || usage ;;
    --phase-branch) PHASE_BRANCH="${2:-}"; shift 2 || usage ;;
    --default-branch) DEFAULT_BRANCH="${2:-}"; shift 2 || usage ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$MERGE_METHOD" ] && [ -n "$APPROVED_SHA" ] && [ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$PHASE_BRANCH" ] && [ -n "$DEFAULT_BRANCH" ] || usage

case "$MERGE_METHOD" in squash|rebase|merge) ;; *) echo "MERGE METHOD UNKNOWN — stop"; exit 1 ;; esac
CURRENT_SHA="$(gh pr view "$PR" -R "$REPO" --json headRefOid --jq .headRefOid)"
[ "$CURRENT_SHA" = "$APPROVED_SHA" ] || { echo "SIGN-OFF INVALID — PR HEAD CHANGED"; exit 1; }
PR_IDENTITY="$(gh pr view "$PR" -R "$REPO" --json state,isCrossRepository,headRefName,baseRefName --jq '[.state, .isCrossRepository, .headRefName, .baseRefName] | @tsv')"
[ "$PR_IDENTITY" = "$(printf 'OPEN\tfalse\t%s\t%s' "$PHASE_BRANCH" "$DEFAULT_BRANCH")" ] \
  || { echo "PR IDENTITY CHANGED — return to the gate"; exit 1; }
MERGE_RC=0
gh pr merge "$PR" -R "$REPO" "--$MERGE_METHOD" --match-head-commit "$APPROVED_SHA" || MERGE_RC=$?
OUTCOME="$(gh api graphql -F owner="${REPO%/*}" -F name="${REPO#*/}" -F number="$PR" \
  -f query='query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){state headRefOid mergeQueueEntry{position} autoMergeRequest{enabledAt}}}}' \
  --jq '.data.repository.pullRequest | [.state, .headRefOid, (if .mergeQueueEntry != null then "queued" elif .autoMergeRequest != null then "auto" else "none" end)] | @tsv')"
IFS=$'\t' read -r STATE CURRENT_SHA PENDING <<< "$OUTCOME"
[ "$CURRENT_SHA" = "$APPROVED_SHA" ] || { echo "SIGN-OFF INVALID — PR HEAD CHANGED"; exit 1; }
case "$STATE" in
  MERGED) echo "MERGED — continue to tag verification" ;;
  OPEN)
    case "$PENDING" in
      queued) echo "QUEUED — wait for completion; resume at step 2, do not tag" ;;
      auto) echo "PENDING — auto-merge awaits requirements; resume at step 2, do not tag" ;;
      *) echo "MERGE NOT CONFIRMED — command exit $MERGE_RC; inspect checks, reviews and queue status" ;;
    esac
    exit 1 ;;
  *) echo "NOT MERGED — state $STATE; stop"; exit 1 ;;
esac

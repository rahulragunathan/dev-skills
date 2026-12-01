#!/usr/bin/env bash
# release-tag.sh — Confirm the approved PR merged, and publish its tag at the merge commit; safe to rerun.
#
#   bash release-tag.sh --approved-sha VALUE --pr VALUE --repo VALUE --tag VALUE --origin-url VALUE --origin-push-url VALUE [--host github|azure] [--repo-id GUID]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when the tag is published at the merge commit; 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: release-tag.sh --approved-sha VALUE --pr VALUE --repo VALUE --tag VALUE --origin-url VALUE --origin-push-url VALUE [--host github|azure] [--repo-id GUID]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
APPROVED_SHA="" PR="" REPO="" TAG="" ORIGIN_URL="" ORIGIN_PUSH_URL="" HOST=github REPO_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --approved-sha) val "${2-}"; APPROVED_SHA="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --tag) val "${2-}"; TAG="$2"; shift 2 ;;
    --origin-url) val "${2-}"; ORIGIN_URL="$2"; shift 2 ;;
    --origin-push-url) val "${2-}"; ORIGIN_PUSH_URL="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; HOST="${2:-github}"; shift 2 ;;   # empty in an older record
    --repo-id) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; REPO_ID="$2"; shift 2 ;;   # empty on GitHub
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$APPROVED_SHA" ] && [ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$TAG" ] && [ -n "$ORIGIN_URL" ] && [ -n "$ORIGIN_PUSH_URL" ] || usage

# Host calls go through repo_manager.py, beside this script, so the steps read the same on
# GitHub and Azure DevOps. --repo-id goes every time, empty on GitHub: bash 3.2 keeps
# ${REPO_ID:+--repo-id "$REPO_ID"} as one word.
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@" --host "$HOST" --repo "$REPO" --repo-id "$REPO_ID"; }

CURRENT_SHA="$(rmgr pr-view --pr "$PR" --fields headRefOid)"
[ "$CURRENT_SHA" = "$APPROVED_SHA" ] || { echo "SIGN-OFF INVALID — PR HEAD CHANGED"; exit 1; }
IFS=$'\t' read -r STATE SHA <<< "$(rmgr pr-view --pr "$PR" --fields state,mergeCommit)"
[ "$STATE" = MERGED ] || SHA=""
[ -n "$SHA" ] || { echo "NOT MERGED — stop; do not tag"; exit 1; }
git check-ref-format "refs/tags/$TAG"
bash "$here/publish-release.sh" \
  --check-origin "$ORIGIN_URL" "$ORIGIN_PUSH_URL"
git fetch origin
git cat-file -e "$SHA^{commit}"
TAG_REF="refs/tags/$TAG"
REMOTE_TAG="$(git ls-remote origin "$TAG_REF" "$TAG_REF^{}")"
if [ -n "$REMOTE_TAG" ]; then
  PEELED="" DIRECT=""
  while IFS=$'\t' read -r sha ref; do
    case "$ref" in *'^{}') PEELED="$sha" ;; *) DIRECT="$sha" ;; esac
  done <<< "$REMOTE_TAG"
  REMOTE_TAG_SHA="${PEELED:-$DIRECT}"   # an annotated tag's commit is on its peeled line
  [ "$REMOTE_TAG_SHA" = "$SHA" ] || { echo "REMOTE TAG CONFLICT — stop"; exit 1; }
fi
if git show-ref --verify --quiet "$TAG_REF"; then
  LOCAL_TAG_SHA="$(git rev-parse --verify "$TAG_REF^{commit}")"
  [ "$LOCAL_TAG_SHA" = "$SHA" ] || { echo "LOCAL TAG CONFLICT — stop"; exit 1; }
elif [ -n "$REMOTE_TAG" ]; then
  git fetch origin "$TAG_REF:$TAG_REF"
  [ "$(git rev-parse --verify "$TAG_REF^{commit}")" = "$SHA" ] || { echo "FETCHED TAG CONFLICT — stop"; exit 1; }
else
  git tag "$TAG" "$SHA"
fi
if [ -z "$REMOTE_TAG" ]; then
  bash "$here/publish-release.sh" \
    --check-origin "$ORIGIN_URL" "$ORIGIN_PUSH_URL"
  git push origin "$TAG_REF:$TAG_REF" || { echo "TAG PUSH FAILED — retain local tag; resume step 5"; exit 1; }
fi
echo "TAG VERIFIED AND PUBLISHED: $TAG at $SHA"

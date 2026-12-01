#!/usr/bin/env bash
# publish-record.sh — Publish the review record on the PR, naming the gate SHA it was reviewed at:
# the description on GitHub, a closed thread on Azure DevOps.
#
#   bash publish-record.sh --gate-sha VALUE --pr VALUE --repo VALUE --record-file VALUE [--host github|azure] [--repo-id GUID]
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when published at the gate SHA; 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: publish-record.sh --gate-sha VALUE --pr VALUE --repo VALUE --record-file VALUE [--host github|azure] [--repo-id GUID]" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
GATE_SHA="" PR="" REPO="" RECORD_FILE="" HOST=github REPO_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --gate-sha) val "${2-}"; GATE_SHA="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --record-file) val "${2-}"; RECORD_FILE="$2"; shift 2 ;;
    --host) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; HOST="${2:-github}"; shift 2 ;;   # empty in an older record
    --repo-id) [ $# -ge 2 ] || usage; case "$2" in -*) usage ;; esac; REPO_ID="$2"; shift 2 ;;   # empty on GitHub
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$GATE_SHA" ] && [ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$RECORD_FILE" ] || usage

# Host calls go through repo_manager.py, beside this script, so the steps read the same on
# GitHub and Azure DevOps. --repo-id goes every time, empty on GitHub: bash 3.2 keeps
# ${REPO_ID:+--repo-id "$REPO_ID"} as one word.
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@" --host "$HOST" --repo "$REPO" --repo-id "$REPO_ID"; }

pr_head() { rmgr pr-view --pr "$PR" --fields headRefOid; }
[ "$(git rev-parse HEAD)" = "$GATE_SHA" ] && [ "$(pr_head)" = "$GATE_SHA" ] \
  || { echo "HEAD MOVED SINCE THE GATE — stop"; exit 1; }
# The record names the head it was reviewed at, so a later push shows it is stale.
# repo_manager.py reads it whole before calling the host, so an empty or unreadable record
# publishes nothing. GitHub gets it on stdin; Azure DevOps through a JSON file in a temporary
# folder, removed afterwards (KI-171: older Windows Pythons give it its parent's permissions).
rmgr pr-publish-record --pr "$PR" --gate-sha "$GATE_SHA" --record-file "$RECORD_FILE" \
  || { echo "CANNOT PUBLISH THE REVIEW RECORD — see the reason above"; exit 1; }
# Detection, not prevention: a head that differs from the gate's afterwards is reported.
AFTER="$(pr_head)" || AFTER=""
case "$AFTER" in
  "$GATE_SHA") ;;
  *[!0-9a-f]*|'') echo "CANNOT READ THE PR HEAD AFTER PUBLISHING — check by hand whether the record is stale"; exit 1 ;;
  *) echo "PR HEAD MOVED WHILE THE RECORD WAS PUBLISHED — the record is stale"; exit 1 ;;
esac

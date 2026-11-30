#!/usr/bin/env bash
# publish-record.sh — Publish the review record as the PR description, naming the gate SHA it was reviewed at.
#
#   bash publish-record.sh --gate-sha VALUE --pr VALUE --repo VALUE --record-file VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when published at the gate SHA; 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

usage() { echo "usage: publish-record.sh --gate-sha VALUE --pr VALUE --repo VALUE --record-file VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
GATE_SHA="" PR="" REPO="" RECORD_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --gate-sha) val "${2-}"; GATE_SHA="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    --record-file) val "${2-}"; RECORD_FILE="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$GATE_SHA" ] && [ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$RECORD_FILE" ] || usage

pr_head() { gh pr view "$PR" -R "$REPO" --json headRefOid --jq .headRefOid; }
[ "$(git rev-parse HEAD)" = "$GATE_SHA" ] && [ "$(pr_head)" = "$GATE_SHA" ] \
  || { echo "HEAD MOVED SINCE THE GATE — stop"; exit 1; }
# The body names the head it was reviewed at, so a later push shows the record is stale.
# It is read whole before gh starts, so a failed read publishes nothing, and goes on
# stdin, so no copy is left on disk.
RECORD="$(cat "$RECORD_FILE")" && [ -n "$RECORD" ] || { echo "CANNOT READ THE REVIEW RECORD — nothing published"; exit 1; }
printf 'Review record for %s.\n\n%s\n' "$GATE_SHA" "$RECORD" | gh pr edit "$PR" -R "$REPO" --body-file -
# Detection, not prevention: a head that differs from the gate's afterwards is reported.
AFTER="$(pr_head)" || AFTER=""
case "$AFTER" in
  "$GATE_SHA") ;;
  *[!0-9a-f]*|'') echo "CANNOT READ THE PR HEAD AFTER PUBLISHING — check by hand whether the record is stale"; exit 1 ;;
  *) echo "PR HEAD MOVED WHILE THE RECORD WAS PUBLISHED — the record is stale"; exit 1 ;;
esac

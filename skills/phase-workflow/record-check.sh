#!/usr/bin/env bash
# record-check.sh — Check the committed phase record names this PR and the release the CHANGELOG prepares.
#
#   bash record-check.sh --inspected VALUE --pr VALUE --repo VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when it does; 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: record-check.sh --inspected VALUE --pr VALUE --repo VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
INSPECTED="" PR="" REPO=""
while [ $# -gt 0 ]; do
  case "$1" in
    --inspected) val "${2-}"; INSPECTED="$2"; shift 2 ;;
    --pr) val "${2-}"; PR="$2"; shift 2 ;;
    --repo) val "${2-}"; REPO="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$INSPECTED" ] && [ -n "$PR" ] && [ -n "$REPO" ] || usage

VERSION="$(git show "${INSPECTED}:CHANGELOG.md" | grep -m1 -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' | tr -d '#[] ' || true)"
# The first table is this repository's phase; phase-record.py reads it and nothing below it.
RECORD="$(git show "${INSPECTED}:docs/PHASE_RECORD.md")"
READ="$here/phase-record.py"
GOT_REPO="$(printf '%s\n' "$RECORD" | python3 -I "$READ" get REPO)" || GOT_REPO=""
GOT_PR="$(printf '%s\n' "$RECORD" | python3 -I "$READ" get PR)" || GOT_PR=""
GOT_RELEASE="$(printf '%s\n' "$RECORD" | python3 -I "$READ" get Release)" || GOT_RELEASE=""
[ -n "$PR" ] && [ -n "$REPO" ] && [ -n "$VERSION" ] && [ "$GOT_REPO" = "$REPO" ] \
  && [ "$GOT_PR" = "$PR" ] && [ "$GOT_RELEASE" = "v$VERSION" ] \
  || { echo "PHASE RECORD DOES NOT NAME $REPO PR $PR AND v$VERSION — update it"; exit 1; }

#!/usr/bin/env bash
# after-review.sh — Check that only bookkeeping changed after the last review pass, and print the head it inspected.
#
#   bash after-review.sh --reviewed VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when only bookkeeping changed (it prints `Inspected: <sha>` and those patches); 1 with a reason line otherwise. 64 on usage.

set -euo pipefail

usage() { echo "usage: after-review.sh --reviewed VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
REVIEWED=""
while [ $# -gt 0 ]; do
  case "$1" in
    --reviewed) val "${2-}"; REVIEWED="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$REVIEWED" ] || usage

REVIEWED_SHA="$(git rev-parse --verify "$REVIEWED^{commit}")"
INSPECTED="$(git rev-parse --verify HEAD)"   # the gate below must find this same head
echo "Inspected: $INSPECTED — pass it to record-check.sh and gate.sh as --inspected"
SHALLOW="$(git rev-parse --is-shallow-repository)"
[ "$SHALLOW" = false ] || { echo "SHALLOW HISTORY — check the full repository"; exit 1; }
git merge-base --is-ancestor "$REVIEWED_SHA" "$INSPECTED" || { echo "REVIEWED COMMIT REWRITTEN — run a full pass"; exit 1; }
MERGES="$(git rev-list --merges "$REVIEWED_SHA..$INSPECTED")"
[ -z "$MERGES" ] || { echo "MERGE AFTER REVIEW — rebase the commits after $REVIEWED_SHA instead, or run a narrow pass that covers the merge"; exit 1; }
# Check each commit as well as the endpoints so a change and its revert count.
CHANGED="$(git --no-pager diff --no-ext-diff --no-renames --ignore-submodules=none --name-only "$REVIEWED_SHA" "$INSPECTED")" \
  || { echo "CANNOT LIST THE CHANGES SINCE REVIEW — stop"; exit 1; }
PER_COMMIT="$(git --no-pager log --no-show-signature --no-renames --ignore-submodules=none --name-only --format= "$REVIEWED_SHA..$INSPECTED")" \
  || { echo "CANNOT LIST EACH COMMIT'S FILES — stop"; exit 1; }
OTHER=""
while IFS= read -r f; do
  case "$f" in
    ''|CHANGELOG.md|docs/PHASE_RECORD.md|docs/ROADMAP.md|docs/KNOWN_ISSUES.md|docs/ENHANCEMENTS.md|docs/OPEN_QUESTIONS.md) ;;
    *) OTHER="$OTHER  $f"$'\n' ;;
  esac
done <<< "$CHANGED"$'\n'"$PER_COMMIT"
[ -z "$OTHER" ] || { printf 'CHANGED AFTER REVIEW — needs a narrow pass:\n%s\n' "$OTHER"; exit 1; }
# Keep the message with its patch so the reviewer can match each change to its finding.
git --no-pager log --no-show-signature -p --no-ext-diff --no-textconv --no-renames --ignore-submodules=none \
  --format='=== %h%n%B' "$REVIEWED_SHA..$INSPECTED" -- \
  CHANGELOG.md docs/PHASE_RECORD.md docs/ROADMAP.md docs/KNOWN_ISSUES.md docs/ENHANCEMENTS.md docs/OPEN_QUESTIONS.md

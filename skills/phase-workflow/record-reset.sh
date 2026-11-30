#!/usr/bin/env bash
# record-reset.sh — The phase's last commit: put the record back to "No phase in flight." and
# push it.
#
#   bash record-reset.sh --phase-branch VALUE
#
# phase-workflow's SKILL.md says where each value comes from: the phase record, the hand-off, or
# an earlier step's output. Nothing is read from the caller's environment.
#
# Exit 0 when committed and pushed; 1 on a dirty tree or a failed step. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
usage() { echo "usage: record-reset.sh --phase-branch VALUE" >&2; exit 64; }
val() { case "${1-}" in ''|-*) usage ;; esac; }   # a value: present, and not another flag
PHASE_BRANCH=""
while [ $# -gt 0 ]; do
  case "$1" in
    --phase-branch) val "${2-}"; PHASE_BRANCH="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) usage ;;
  esac
done
[ -n "$PHASE_BRANCH" ] || usage

[ -z "$(git status --porcelain)" ] || { echo "TREE DIRTY — commit the work first"; exit 1; }
python3 -I "$here/phase-record.py" reset \
  < docs/PHASE_RECORD.md > docs/PHASE_RECORD.md.new
mv docs/PHASE_RECORD.md.new docs/PHASE_RECORD.md
git add docs/PHASE_RECORD.md
git commit -qm "Reset the phase record for the merge"
git push -q origin "HEAD:refs/heads/$PHASE_BRANCH"

#!/usr/bin/env bash
# discover-repo.sh — Phase start's discovery: print the values §2 step 3 records.
#
#   bash discover-repo.sh
#
# Run from the repository root. It reads origin, checks its URLs, finds the host (GitHub or
# Azure DevOps), the repository, its GUID on Azure DevOps, the default branch and the first
# allowed merge method, fetches the default branch, and prints one KEY=VALUE line each:
# ORIGIN_URL, ORIGIN_PUSH_URL, HOST, REPO, REPO_ID (empty on GitHub), DEFAULT_BRANCH and
# MERGE_METHOD. Host calls go through repo_manager.py, beside this script.
#
# Exit 0 with every value printed; 1 with a reason line when one cannot be found. 64 on usage.

set -euo pipefail

here="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
case "$#:${1-}" in
  0:) ;;
  1:-h|1:--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "usage: discover-repo.sh" >&2; exit 64 ;;
esac

# On Windows the interpreter on PATH may be the Microsoft Store stub, which opens the Store.
python3 -I -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null \
  || { echo "PYTHON3 MISSING OR TOO OLD — install Python 3.9 or later (on Windows, not the Microsoft Store stub)"; exit 1; }
rmgr() { python3 -I -X utf8 "$here/repo_manager.py" "$@"; }

ORIGIN_URL="$(git remote get-url origin)"
ORIGIN_PUSH_URL="$(git remote get-url --push origin)"
bash "$here/publish-release.sh" --check-origin "$ORIGIN_URL" "$ORIGIN_PUSH_URL"
HOST="$(rmgr host)" || { echo "ORIGIN IS NEITHER GITHUB NOR AZURE DEVOPS — stop"; exit 1; }
case "$HOST" in
  github) command -v gh >/dev/null || { echo "GH MISSING — install the GitHub CLI and run gh auth login"; exit 1; } ;;
  azure) command -v az >/dev/null || command -v az.cmd >/dev/null || { echo "AZ MISSING — install the Azure CLI and its azure-devops extension, and run az login"; exit 1; } ;;
esac
REPO="$(rmgr repo-identity --host "$HOST")"
REPO_ID=""
# The same call shape as the step scripts; --repo-id is added once REPO_ID is known.
on_repo() { rmgr "$@" --host "$HOST" --repo "$REPO" ${REPO_ID:+--repo-id "$REPO_ID"}; }
[ "$HOST" = github ] || REPO_ID="$(on_repo repo-id)"
DEFAULT_BRANCH="$(on_repo default-branch)"
[ -n "$REPO" ] && [ -n "$DEFAULT_BRANCH" ] || { echo "REPO OR DEFAULT BRANCH UNKNOWN — stop"; exit 1; }
git check-ref-format "refs/heads/$DEFAULT_BRANCH"
METHODS="$(on_repo merge-methods)"
MERGE_METHOD="${METHODS%% *}"
case "$MERGE_METHOD" in squash|rebase|merge) ;; *) echo "NO ALLOWED MERGE METHOD — stop"; exit 1 ;; esac
git fetch -q origin "+refs/heads/${DEFAULT_BRANCH}:refs/remotes/origin/${DEFAULT_BRANCH}"
git rev-parse -q --verify "refs/remotes/origin/$DEFAULT_BRANCH^{commit}" >/dev/null
printf 'ORIGIN_URL=%s\nORIGIN_PUSH_URL=%s\nHOST=%s\nREPO=%s\nREPO_ID=%s\nDEFAULT_BRANCH=%s\nMERGE_METHOD=%s\n' \
  "$ORIGIN_URL" "$ORIGIN_PUSH_URL" "$HOST" "$REPO" "$REPO_ID" "$DEFAULT_BRANCH" "$MERGE_METHOD"

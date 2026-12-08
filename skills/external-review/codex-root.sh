#!/usr/bin/env bash
# codex-root.sh — build a pruned copy of HEAD for a repo-rooted reviewer.
#
# Usage:
#   codex-root.sh <dir> [--exclude <path>]...
#   codex-root.sh --remove <dir>
#
# Codex reads the tree it is rooted at, so a bundle exclusion does not reach it
# and neither does a sentence in the prompt telling it what to ignore. This
# exports HEAD to <dir> and deletes the excluded paths from the export.
#
# Copies regular-file blobs at HEAD, except under the literal root-relative
# exclusions, through codex_root_export.py beside this script, which refuses
# the whole export, and leaves nothing behind, for the names its docstring
# lists. Omits symlinks and submodules and reports them on stderr. Archive
# attributes cannot remove or rewrite the exported blobs. The source tree is
# never edited. <dir> may be a drive-letter path.
#
# No .git is exported, so the reviewer needs --skip-git-repo-check. The export
# has no history: inline phase diffs and plans in the prompt. This is a scope
# aid, not read isolation from the original repository or the rest of the host.
# Remove the export with codex-root.sh --remove <dir> when the review is
# finished: on Windows it removes paths deeper than 260 characters too. It
# removes only an empty folder or an export, and refuses a link or junction.
#
# Exit 0 when the pruned root is ready; exit 1 on any refusal or failure.

set -uo pipefail
case "${1:-}" in -h|--help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "${BASH_SOURCE[0]}"; exit 0 ;; esac

# stdout is exclusively the successful root path, including in command substitution.
exec 3>&1 1>&2

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REMOVE=""
[ "${1:-}" = --remove ] && { REMOVE=1; shift; }
DEST="${1:?usage: codex-root.sh <dir> [--exclude <path>]... | --remove <dir>}"
shift
[ -z "$REMOVE" ] || [ $# -eq 0 ] || { echo "--remove takes only the folder"; exit 1; }

EXCL=(); EXCL_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --exclude)
      [ -n "${2:-}" ] || { echo "--exclude needs a path"; exit 1; }
      EXCL+=("$2"); EXCL_ARGS+=(--exclude "$2"); shift 2 ;;
    *) echo "unknown argument: $1"; exit 1 ;;
  esac
done

if [ -n "$REMOVE" ]; then
  # Checked before any conversion: Git Bash's cygpath resolves link/., link/ and .. through a
  # junction, so Python would see the target and not the link. A trailing separator is dropped,
  # which leaves a link as the last component, where the exporter refuses it.
  CHECK="${DEST//\\//}"
  while [ "${CHECK%/}" != "$CHECK" ] && [ "$CHECK" != / ]; do CHECK="${CHECK%/}"; DEST="${DEST%[/\\]}"; done
  case "/$CHECK/" in *'/../'*) echo "REMOVE REFUSED: $DEST holds '..'; name the export directly"; exit 1 ;; esac
  case "/$CHECK" in */.) echo "REMOVE REFUSED: $DEST ends in '.'; name the export directly"; exit 1 ;; esac
fi
case "$DEST" in
  /*) ;;
  [A-Za-z]:[/\\]*) DEST="$(cygpath -u "$DEST")" || exit 1 ;;   # Git Bash on Windows
  *) DEST="$PWD/$DEST" ;;
esac
# Python is native on Windows: it gets the path in its own form, converted once, here.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
# Under MSYS_NO_PATHCONV every path argument is converted here, the script's included.
EXPORT=(env MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$(native "$HERE/codex_root_export.py")")
if [ -n "$REMOVE" ]; then
  "${EXPORT[@]}" --remove "$(native "$DEST")" || { echo "REMOVE FAILED: $DEST"; exit 1; }
  exit 0
fi

REPO="$(git rev-parse --show-toplevel)" || { echo "NOT A GIT REPOSITORY"; exit 1; }
cd -- "$REPO" || exit 1
if [ "${#EXCL[@]}" -gt 0 ]; then
  for e in "${EXCL[@]}"; do
    case "/$e/" in *'/../'*|*'/./'*|*'//'*) echo "EXCLUSION MUST BE A ROOT-RELATIVE PATH: $e"; exit 1 ;; esac
  done
fi
[ -e "$DEST" ] && { echo "TARGET EXISTS: $DEST"; exit 1; }

# The worktree is built from HEAD, so uncommitted work is not in it. Reviewing
# HEAD while the tree says something else is worse than not reviewing.
# Every untracked file counts, whatever status.showUntrackedFiles says.
TREE_STATE="$(git status --porcelain --untracked-files=all)" \
  || { echo "CANNOT READ TREE STATUS — refusing"; exit 1; }
[ -z "$TREE_STATE" ] \
  || { echo "TREE IS DIRTY — commit first; the reviewer only ever sees HEAD"; exit 1; }

# Every exclusion must match something tracked. A typo would otherwise leave the
# area in place while the caller believes it was pruned — which is the failure
# this script exists to prevent, arriving by a different route.
if [ "${#EXCL[@]}" -gt 0 ]; then
  for e in "${EXCL[@]}"; do
    [ -n "$(git --literal-pathspecs ls-files -- "$e")" ] || { echo "EXCLUSION MATCHES NOTHING: $e"; exit 1; }
  done
fi

mkdir -p "$DEST" || { echo "CANNOT CREATE $DEST"; exit 1; }
# Git discovers parent repositories, including through symlinked parents.
DEST="$(cd -- "$DEST" && pwd -P)" || exit 1
if git -C "$DEST" rev-parse --git-dir >/dev/null 2>&1; then
  echo "ENCLOSING REPOSITORY — refusing to export here"
  rmdir "$DEST" 2>/dev/null || true
  exit 1
fi
# Read committed blobs directly: archive attributes may omit or rewrite files.
# Links are omitted so none can lead back into excluded content or another tree.
"${EXPORT[@]}" "$(native "$DEST")" ${EXCL_ARGS[@]+"${EXCL_ARGS[@]}"} \
  || { echo "EXPORT FAILED — do not root a reviewer here"; exit 1; }

# An export must carry no repository. If one appeared, the excluded paths would
# be readable through it and the exclusion would be filesystem theatre.
[ ! -e "$DEST/.git" ] || { echo "EXPORT CONTAINS .git — refusing"; exit 1; }

# Verify the exclusions rather than trusting the exit status: this is the whole
# point of the script, and a partial export looks like a clean one.
for e in ${EXCL[@]+"${EXCL[@]}"}; do
  [ ! -e "$DEST/$e" ] || { echo "EXCLUSION REACHED THE EXPORT: $e — do not root a reviewer here"; exit 1; }
done

echo "$DEST" >&3
exit 0

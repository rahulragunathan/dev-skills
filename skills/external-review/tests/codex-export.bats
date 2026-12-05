#!/usr/bin/env bats
#
# The Codex export on every OS: HEAD's tree is checked before anything is written, so no file
# lands somewhere other than where git says, and a deep path is written and removed on Windows.
# Fixtures are built with git plumbing, not checkouts, since a checkout of these names fails on
# the very systems the checks protect. Every test names the condition that turns it red.

bats_require_minimum_version 1.5.0
load helpers/setup

setup() {
  unset CLAUDE_PLUGIN_ROOT
  setup_capture_env
  export DEST="$TEST_TMP/export"
  export CODEX_ROOT="$BATS_TEST_DIRNAME/../codex-root.sh"
}

teardown() { teardown_capture_env; }

windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }

# commit_paths PATH...: make HEAD a commit holding exactly these paths (plus kept.txt), each
# file's content its own path. The entries are marked skip-worktree, so the tree stays clean.
commit_paths() {
  local p blob
  for p in "$@"; do
    blob="$(printf '%s\n' "$p" | git hash-object -w --stdin)"
    printf '100644 %s\t%s\0' "$blob" "$p"
  done | git -c core.protectNTFS=false -c core.protectHFS=false update-index -z --add --index-info
  git commit -qm fixture
  git ls-files -z | git update-index -z --skip-worktree --stdin
}

@test "a tree path Windows cannot store is refused, and nothing is left behind" {
  # Fails if the export writes a name that Windows would store elsewhere or refuse halfway
  # (a device name, a trailing dot, a backslash taken as a separator), leaving a partial root.
  local name base; base="$(git rev-parse HEAD)"
  for name in 'back\slash' 'col:on' 'what?' 'star*' 'lt<' 'gt>' 'pi|pe' 'quo"te' 'dot.' 'space ' \
      'CON' 'nul.md' 'Com1.txt' 'dir/AUX/f' "ctl$(printf '\001')x"; do
    git reset -q --soft "$base" && git read-tree "$base"
    commit_paths "sub/$name"
    run --separate-stderr bash "$CODEX_ROOT" "$DEST"
    [ "$status" -eq 1 ] || { echo "accepted: $name / $stderr"; false; }
    [[ "$stderr" == *"refusing"* ]] || { echo "$name: $stderr"; false; }
    [ ! -e "$DEST" ] || { echo "left behind for $name"; ls -R "$DEST"; false; }
  done
}

@test "two tree paths that differ only in case at any level are refused" {
  # Fails if a case-insensitive filesystem would merge Guide/ and guide/ and one file would
  # overwrite or join the other.
  commit_paths 'Guide/a.md' 'guide/b.md'
  run --separate-stderr bash "$CODEX_ROOT" "$DEST"
  [ "$status" -eq 1 ] || { echo "$stderr"; false; }
  [[ "$stderr" == *"differ only in case"* ]] || { echo "$stderr"; false; }
  [ ! -e "$DEST" ] || false
}

@test "a name inside an exclusion is not checked or written" {
  # Fails if an excluded area holding a Windows device name blocks the export of everything else.
  commit_paths 'held/CON' 'kept/ok.md'
  run --separate-stderr bash "$CODEX_ROOT" "$DEST" --exclude held
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ -f "$DEST/kept/ok.md" ] || false
  [ ! -e "$DEST/held" ] || false
}

@test "a path deeper than 260 characters is exported, and removed with --remove" {
  # Fails on Windows if the export writes or removes through ordinary paths, which stop at 260
  # characters.
  local deep="" i
  for i in 1 2 3 4 5 6; do deep="${deep}component-$i-$(printf 'x%.0s' $(seq 1 36))/"; done
  deep="${deep}file.md"
  commit_paths "$deep"
  run --separate-stderr bash "$CODEX_ROOT" "$DEST"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  local full; full="$(cd "$DEST" && pwd -W 2>/dev/null || pwd)/$deep"
  [ "${#full}" -gt 265 ] || { echo "only ${#full} characters"; false; }
  [ "$(cat "$DEST/$deep")" = "$deep" ] || false
  run --separate-stderr bash "$CODEX_ROOT" --remove "$DEST"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ ! -e "$DEST" ] || false
}

@test "an untracked file is refused even when status hides untracked files" {
  # Fails if the dirty-tree check reads git status under the repository's own
  # status.showUntrackedFiles=no, and reviews HEAD while a new file sits beside it.
  git config status.showUntrackedFiles no
  printf 'new\n' > untracked.txt
  run --separate-stderr bash "$CODEX_ROOT" "$DEST"
  [ "$status" -eq 1 ] || { echo "$stderr"; false; }
  [[ "$stderr" == *"DIRTY"* ]] || { echo "$stderr"; false; }
}

@test "on Windows, a drive-letter destination lands where asked" {
  # Fails if codex-root.sh treats C:/... as a relative path and exports under the current folder.
  windows || skip "drive letters exist only on Windows"
  local asked; asked="$(cygpath -m "$TEST_TMP")/drive-dest"
  run --separate-stderr bash "$CODEX_ROOT" "$asked"
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ -f "$TEST_TMP/drive-dest/kept.txt" ] || { ls "$TEST_TMP"; false; }
}

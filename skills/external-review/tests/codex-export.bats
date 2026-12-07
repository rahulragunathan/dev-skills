#!/usr/bin/env bats
#
# The Codex export on every OS: HEAD's tree is checked before anything is written, so no file
# lands somewhere other than where git says, and a deep path is written and removed on Windows.
# The tree tests build HEAD with git mktree (helpers/tree-commit.py), since Git for Windows will
# not stage these names, and run codex_root_export.py, which reads HEAD alone; codex-root.sh's
# own checks (the dirty tree, the destination) are tested through it. Every test names the
# condition that turns it red.

bats_require_minimum_version 1.5.0
load helpers/setup

setup() {
  unset CLAUDE_PLUGIN_ROOT
  setup_capture_env
  export DEST="$TEST_TMP/export"
  export CODEX_ROOT="$BATS_TEST_DIRNAME/../codex-root.sh"
  export EXPORTER="$BATS_TEST_DIRNAME/../codex_root_export.py"
}

teardown() { teardown_capture_env; }

windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }

tree_commit() { python3 -I -X utf8 "$BATS_TEST_DIRNAME/helpers/tree-commit.py" "$@"; }

# export_head [--exclude P]...: run the exporter on HEAD into a new, empty $DEST.
export_head() {
  mkdir "$DEST"
  local native=(echo); command -v cygpath >/dev/null && native=(cygpath -m)
  MSYS_NO_PATHCONV=1 python3 -I -X utf8 "$("${native[@]}" "$EXPORTER")" "$("${native[@]}" "$DEST")" "$@"
}

# export_head_on <platform> [--exclude P]...: export_head as if sys.platform were <platform>, so
# the macOS and Linux name rules are both tested on either host. Not for Windows, where os.name
# decides the rules.
export_head_on() {
  local platform="$1"; shift
  mkdir "$DEST"
  python3 -I -X utf8 -c 'import runpy, sys; sys.platform = sys.argv[1]; sys.argv = sys.argv[2:]; runpy.run_path(sys.argv[0], run_name="__main__")' \
    "$platform" "$EXPORTER" "$DEST" "$@"
}

@test "a tree path Windows cannot store is refused, and nothing is left behind" {
  # Fails if the export writes a name that Windows would store elsewhere or refuse halfway
  # (a device name, a trailing dot, a backslash taken as a separator), leaving a partial root.
  windows || skip "Windows name rules; macOS and Linux store these names, as the next test checks"
  local name base; base="$(git rev-parse HEAD)"
  for name in 'back\slash' 'col:on' 'what?' 'star*' 'lt<' 'gt>' 'pi|pe' 'quo"te' 'dot.' 'space ' \
      'CON' 'nul.md' 'Com1.txt' 'dir/AUX/f' "ctl$(printf '\001')x"; do
    git update-ref HEAD "$base"
    tree_commit 'a-ok.md' "sub/$name"
    run --separate-stderr export_head
    [ "$status" -eq 1 ] || { echo "accepted: $name / $stderr"; false; }
    [[ "$stderr" == *"refusing"* ]] || { echo "$name: $stderr"; false; }
    [ ! -e "$DEST" ] || { echo "left behind for $name"; ls -R "$DEST"; false; }
  done
}

@test "on macOS and Linux, a name Windows cannot store is exported where git says" {
  # Fails if the Windows name rules run on a host whose filesystem stores these names: a
  # repository tracking drivers/aux.c could not be reviewed on macOS or Linux.
  windows && skip "Windows refuses these names, as the previous test checks"
  local platform name names=('aux.c' 'nul.txt' 'Com1.txt' 'col:on' 'what?' 'dot.' 'space ' 'back\slash')
  for platform in darwin linux; do
    rm -rf "$DEST"
    tree_commit "${names[@]/#/sub/}"
    run --separate-stderr export_head_on "$platform"
    [ "$status" -eq 0 ] || { echo "$platform: $stderr"; false; }
    for name in "${names[@]}"; do
      [ "$(cat "$DEST/sub/$name")" = "sub/$name" ] || { echo "$platform: $name"; ls -a "$DEST/sub"; false; }
    done
  done
}

@test "on Linux, two tree paths that differ only in case are both exported" {
  # Fails if the case rule runs on a filesystem that keeps case: a repository tracking Makefile
  # and makefile could not be reviewed on Linux.
  windows && skip "Windows folds case, as the next test checks"
  tree_commit 'Guide/a.md' 'guide/b.md'
  run --separate-stderr export_head_on linux
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ -f "$DEST/Guide/a.md" ] && [ -f "$DEST/guide/b.md" ] || false
}

@test "two tree paths that differ only in case at any level are refused" {
  # Fails if a case-insensitive filesystem would merge Guide/ and guide/ and one file would
  # overwrite or join the other. Windows and macOS fold case; this runs on the real host there.
  if ! windows; then export_head() { export_head_on darwin "$@"; }; fi
  tree_commit 'Guide/a.md' 'guide/b.md'
  run --separate-stderr export_head
  [ "$status" -eq 1 ] || { echo "$stderr"; false; }
  [[ "$stderr" == *"differ only in case"* ]] || { echo "$stderr"; false; }
  [ ! -e "$DEST" ] || false
}

@test "a name inside an exclusion is not checked or written" {
  # Fails if an excluded area holding a Windows device name blocks the export of everything else.
  tree_commit 'held/CON' 'kept/ok.md'
  run --separate-stderr export_head --exclude held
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
  tree_commit "$deep"
  run --separate-stderr export_head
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

# git_spy <script body>: put a native git first on PATH that runs the body, then the real git.
git_spy() {
  local real; real="$(command -v git)"
  mkdir -p "$TEST_TMP/spy"
  { printf '#!/usr/bin/env bash\n%s\n' "$1"; printf 'exec %q "$@"\n' "$real"; } > "$TEST_TMP/spy/git"
  python3 -I -X utf8 "$BATS_TEST_DIRNAME/helpers/native-fakes.py" "$TEST_TMP/native" git >/dev/null
  export FAKE_BIN="$TEST_TMP/spy"
  if windows; then FAKE_BASH="$(cygpath -w "$(command -v bash)")"; export FAKE_BASH; fi
}

@test "the exporter does not start git from inside the repository" {
  # Fails if the exporter runs git with the repository as its working folder: on Windows a
  # program named git.exe committed at the repository's root then runs before the one on PATH.
  git_spy '[ -e .git ] && touch "$TEST_TMP/GIT-IN-REPO"'
  printf 'x\n' > a.md && git add a.md && git commit -qm a
  PATH="$TEST_TMP/native/bin:$PATH" run --separate-stderr export_head
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  [ -f "$DEST/a.md" ] || false
  [ ! -e "$TEST_TMP/GIT-IN-REPO" ] || false
}

@test "--remove refuses a link, and leaves what it points to as it was" {
  # Fails if removal follows a link: rmtree refuses it, and the error handler then changes the
  # target's mode and reports success with the link still there.
  windows && skip "a POSIX link; Windows junctions are refused by the scratchpad check"
  mkdir -m 755 "$TEST_TMP/target"; ln -s "$TEST_TMP/target" "$TEST_TMP/link"
  run --separate-stderr python3 -I -X utf8 "$EXPORTER" --remove "$TEST_TMP/link"
  [ "$status" -eq 1 ] || { echo "$status $stderr"; false; }
  [ -L "$TEST_TMP/link" ] || false
  [ "$(stat -c %a "$TEST_TMP/target" 2>/dev/null || stat -f %Lp "$TEST_TMP/target")" = 755 ] || false
}

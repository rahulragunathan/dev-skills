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

# one_name A B: true when the folder the tests write into stores A and B as one name.
one_name() {
  rm -rf "$TEST_TMP/name-probe"; mkdir "$TEST_TMP/name-probe"
  : > "$TEST_TMP/name-probe/$1"
  [ -e "$TEST_TMP/name-probe/$2" ]
}

@test "a tree path Windows cannot store is refused, and nothing is left behind" {
  # Fails if the export writes a name that Windows would store elsewhere or refuse halfway
  # (a device name, a trailing dot, a backslash taken as a separator), leaving a partial root.
  windows || skip "Windows name rules; macOS and Linux store these names, as the next test checks"
  local name base; base="$(git rev-parse HEAD)"
  for name in 'back\slash' 'col:on' 'what?' 'star*' 'lt<' 'gt>' 'pi|pe' 'quo"te' 'dot.' 'space ' \
      'CON' 'nul.md' 'Com1.txt' 'dir/AUX/f'; do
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
  local name names=('aux.c' 'nul.txt' 'Com1.txt' 'col:on' 'what?' 'dot.' 'space ' 'back\slash')
  tree_commit "${names[@]/#/sub/}"
  run --separate-stderr export_head
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  for name in "${names[@]}"; do
    [ "$(cat "$DEST/sub/$name")" = "sub/$name" ] || { echo "$name"; ls -a "$DEST/sub"; false; }
  done
}

@test "two names the destination stores as one are refused; where it keeps both, both are exported" {
  # Fails if the rule comes from the OS rather than the destination: a case-folding folder on
  # Linux merges guide/ into Guide/ and overwrites Makefile with makefile, APFS stores café in
  # NFC and NFD as one name, and case-sensitive APFS refuses a repository it could store. Run it
  # with TMPDIR on each kind of folder.
  local nfc nfd pair base; base="$(git rev-parse HEAD)"
  nfc="$(printf 'caf\303\251')"; nfd="$(printf 'cafe\314\201')"
  for pair in 'Guide/a.md guide/b.md' 'Makefile makefile' "$nfc $nfd"; do
    set -- $pair
    git update-ref HEAD "$base"; rm -rf "$DEST"
    tree_commit "$1" "$2"
    run --separate-stderr export_head
    if one_name "${1%%/*}" "${2%%/*}"; then
      [ "$status" -eq 1 ] || { echo "accepted on a folding destination: $pair"; ls -R "$DEST"; false; }
      [[ "$stderr" == *"under that name"* ]] || { echo "$stderr"; false; }
      [ ! -e "$DEST" ] || { echo "left behind for $pair"; false; }
    else
      [ "$status" -eq 0 ] || { echo "$pair: $stderr"; false; }
      [ "$(ls "$DEST" | wc -l)" -eq 2 ] || { echo "$pair"; ls -R "$DEST"; false; }
      [ "$(cat "$DEST/$1")" = "$1" ] && [ "$(cat "$DEST/$2")" = "$2" ] || { echo "$pair"; false; }
    fi
  done
}

@test "a control character in a name is refused on every OS" {
  # Fails if a name holding a control character is exported on macOS or Linux: the name reaches
  # the reviewer's prompt and the operator's terminal, where an escape or a newline can disguise
  # what was sent.
  tree_commit 'a-ok.md' "sub/ctl$(printf '\033')x"
  run --separate-stderr export_head
  [ "$status" -eq 1 ] || { echo "$stderr"; false; }
  [[ "$stderr" == *"control character"* ]] || { echo "$stderr"; false; }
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

# link_to TARGET LINK: a symlink, or on Windows a junction, which os.path.islink misses before 3.12.
link_to() {
  if windows; then
    python3 -I -c 'import _winapi, sys; _winapi.CreateJunction(sys.argv[1], sys.argv[2])' \
      "$(cygpath -w "$1")" "$(cygpath -w "$2")"
  else
    ln -s "$1" "$2"
  fi
}

@test "--remove refuses an export reached through a link, as the link or as link/." {
  # Fails if removal follows a link to a real export: a junction, which os.path.islink does not
  # see before Python 3.12, or link/., which names the target's own folder. The handler for a
  # read-only file must not report the refusal as success either.
  printf 'x\n' > a.md && git add a.md && git commit -qm a
  run --separate-stderr export_head
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  link_to "$DEST" "$TEST_TMP/link"
  local form
  for form in "$TEST_TMP/link" "$TEST_TMP/link/." "$TEST_TMP/link/"; do
    run --separate-stderr bash "$CODEX_ROOT" --remove "$form"
    [ "$status" -eq 1 ] || { echo "removed through $form: $stderr"; false; }
    [ -f "$DEST/a.md" ] || { echo "$form emptied the export"; false; }
  done
  [ -e "$TEST_TMP/link" ] || false
}

@test "--remove refuses a path holding .., which names a folder by spelling, not where it leads" {
  # Fails if --remove folds .. by name: hop/../export reads as the export beside hop, while the
  # system would follow hop into another folder first.
  printf 'x\n' > a.md && git add a.md && git commit -qm a
  run --separate-stderr export_head
  [ "$status" -eq 0 ] || { echo "$stderr"; false; }
  mkdir -p "$TEST_TMP/elsewhere/deep"; link_to "$TEST_TMP/elsewhere/deep" "$TEST_TMP/hop"
  run --separate-stderr bash "$CODEX_ROOT" --remove "$TEST_TMP/hop/../export"
  [ "$status" -eq 1 ] || { echo "removed by spelling: $stderr"; false; }
  [ -f "$DEST/a.md" ] || false
}

@test "--remove refuses a folder that is not an export, and leaves its files" {
  # Fails if --remove deletes any folder it is given: a wrong placeholder removes the scratchpad.
  mkdir "$TEST_TMP/pad"; printf 'rungs\n' > "$TEST_TMP/pad/rungs"
  run --separate-stderr bash "$CODEX_ROOT" --remove "$TEST_TMP/pad"
  [ "$status" -eq 1 ] || { echo "$stderr"; false; }
  [[ "$stderr" == *"not an export"* ]] || { echo "$stderr"; false; }
  [ -f "$TEST_TMP/pad/rungs" ] || false
}

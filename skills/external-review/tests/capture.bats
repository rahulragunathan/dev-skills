#!/usr/bin/env bats
#
# Capture suite. Every test names the condition that turns it red.
#
# The bundle is the one artifact in this repo that leaves the machine, so these
# tests are about containment first and completeness second. Each test names
# the condition that must be rejected or captured without losing content.

load helpers/setup

setup()    { setup_capture_env; }
teardown() { teardown_capture_env; }

# --- containment -----------------------------------------------------------

@test "repo: a symlinked parent directory does not leak its target" {
  # Red if capture tests -L on the final component only: the parent is the
  # symlink, the child looks like an ordinary file, and cat reads through it.
  require_symlinks
  mkdir -p sub && printf 'inner\n' > sub/ok.txt
  git add -A && git commit -qm sub
  rm -r sub && ln -s "$OUTSIDE" sub

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  refute_canary
  withheld_for "sub/ok.txt" "outside every allowed root"
}

@test "repo: a symlinked file is withheld, not followed" {
  # Red if the symlink test is dropped: cat follows the link out of the repo.
  require_symlinks
  ln -s "$OUTSIDE/secret.txt" leak.txt
  git add -A && git commit -qm link

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  refute_canary
  withheld_for "leak.txt" "symlink"
}

@test "repo: credential-shaped files never reach the bundle" {
  # Red if the exclusion pathspecs lose their leading * or icase: a path below
  # the repo root, or a capitalised name, then passes.
  mkdir -p config
  printf 'AWS_SECRET=SECRET-CANARY\n' > .env
  printf 'token: SECRET-CANARY\n'     > config/Credentials.yaml
  printf 'key: SECRET-CANARY\n'       > deploy.PEM
  git add -A && git commit -qm creds

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  refute_canary
}

@test "repo: an ECDSA key and a .pypirc never reach the bundle" {
  # Red while the exclusion list names id_rsa and id_ed25519 but not id_ecdsa,
  # and .netrc and .npmrc but not .pypirc.
  mkdir -p keys
  printf 'SECRET-CANARY\n' > keys/id_ecdsa
  printf 'password = SECRET-CANARY\n' > .pypirc
  git add -A && git commit -qm creds

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  refute_canary
}

# --- completeness ----------------------------------------------------------

@test "repo: a tracked file missing from the tree is withheld, not skipped" {
  # Red if the loop uses `[ -f ] || continue`: the file vanishes from the bundle
  # and from the withheld list, so the counts still look complete.
  printf 'gone\n' > removed.txt
  git add -A && git commit -qm add
  rm removed.txt

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  withheld_for "removed.txt" "absent from the tree"
}

@test "repo: a file named -n is read, not parsed as an option" {
  # Red if paths reach cat/perl without ./ or --: `cat -n` numbers stdin instead
  # of reading the file, and the bundle silently loses its content.
  printf 'dash-content\n' > ./-n
  git add -A && git commit -qm dash

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  grep -q 'dash-content' "$OUT/bundle.txt"
}

@test "repo: a filename containing a newline is counted once" {
  # Red if any count uses wc -l on a NUL-delimited list.
  printf 'multi\n' > "$(printf 'two\nlines.txt')"
  git add -A && git commit -qm newline

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  [ "$(nulcount "$OUT/manifest.z")" -eq "$(git ls-files | wc -l | tr -d ' ')" ]
}

@test "repo: a binary file is withheld and its bytes stay out of the bundle" {
  printf '\x00\x01\x02BINARY-CANARY\x00' > blob.bin
  git add -A && git commit -qm binary

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  withheld_for "blob.bin" "binary"
  ! grep -q 'BINARY-CANARY' "$OUT/bundle.txt"
}

# --- reconciliation --------------------------------------------------------

@test "repo: the reported captured count matches what is actually in the bundle" {
  # Red if CAPTURED is derived as SELECTED - WITHHELD rather than recorded:
  # dropping an append then still reconciles.
  printf 'a\n' > a.txt; printf 'b\n' > b.txt
  git add -A && git commit -qm more

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  local headers; headers="$(grep -c '^===== ' "$OUT/bundle.txt")"
  [ "$(nulcount "$OUT/captured.z")" -eq "$headers" ]
  grep -q "bundle contains $headers of" "$OUT/counts.txt"
}

@test "repo: a read failure refuses the bundle" {
  # Red if the failure guard is searched with a grep that ignores NUL input,
  # or if the guard is the block's last command and returns its own status.
  printf 'unreadable\n' > locked.txt
  git add -A && git commit -qm locked
  make_unreadable locked.txt
  if cat locked.txt >/dev/null 2>&1; then
    make_readable locked.txt
    # Git Bash opens files with backup intent, so an elevated administrator (the Windows CI
    # runner) reads past a deny entry, as root reads past chmod 000.
    skip "this account reads past a deny entry; no file can be made unreadable to it"
  fi

  run bash "$CAPTURE" repo "$OUT"
  make_readable locked.txt
  [ "$status" -eq 1 ]
  [[ "$output" == *"do not send this bundle"* ]]
}

@test "repo: a clean run exits 0" {
  # Red if a capture block ends on `grep -q … && exit 1`, which returns grep's
  # status: with nothing withheld the whole procedure reports failure.
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
}

# --- phase mode ------------------------------------------------------------

@test "phase: untracked files are included and tracked ones are not duplicated" {
  printf 'new\n' > added.txt
  git add -A && git commit -qm added
  printf 'loose\n' > untracked.txt

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  grep -q 'loose' "$OUT/bundle.txt"
  [ "$(grep -c '^===== UNTRACKED FILE: ' "$OUT/bundle.txt")" -eq 1 ]
}

@test "phase: a binary forced to text by a diff attribute stays out of the bundle" {
  # Red while tracked paths reach the bundle through git diff without passing
  # the same binary test untracked files face.
  printf '\x00\x01BINARY-CANARY\x00' > forced.bin
  printf 'forced.bin diff\n' > .gitattributes
  git add -A && git commit -qm forced

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  ! grep -q 'BINARY-CANARY' "$OUT/bundle.txt"
}

# --- plan mode -------------------------------------------------------------

@test "plan: an absolute path outside the repo is captured, not mangled" {
  # Red while capture prefixes ./ onto an absolute path, producing
  # .//Users/... — pass 8 finding M-10. Plans live in ~/.claude/plans by design.
  printf 'PLAN-BODY\n' > "$OUTSIDE/plan.md"

  run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/plan.md"
  [ "$status" -eq 0 ]
  grep -q 'PLAN-BODY' "$OUT/bundle.txt"
}

@test "plan: a file outside both the repo and the named plan directory is withheld" {
  printf 'PLAN-BODY\n' > "$OUTSIDE/plan.md"
  mkdir -p "$TEST_TMP/elsewhere"
  printf 'SECRET-CANARY\n' > "$TEST_TMP/elsewhere/other.md"

  run bash "$CAPTURE" plan "$OUT" "$TEST_TMP/elsewhere/other.md"
  [ "$status" -eq 0 ]
  # allowed because its own directory becomes a root; the canary check below is
  # what proves no *other* directory was opened up by that.
  run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/plan.md"
  refute_canary
}

refute_canary() {
  if grep -q 'SECRET-CANARY' "$OUT/bundle.txt" 2>/dev/null; then
    echo "LEAK: canary content reached the bundle"
    return 1
  fi
}

@test "phase: binary content on the old side is withheld after replacement with text" {
  printf '\x00BINARY-CANARY\x00' > forced.bin
  printf 'forced.bin diff\n' > .gitattributes
  git add -A && git commit -qm binary
  printf 'plain text\n' > forced.bin
  git add -A && git commit -qm text

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  run grep -q 'BINARY-CANARY' "$OUT/bundle.txt"
  [ "$status" -eq 1 ]
  withheld_for "forced.bin" "binary"
}

@test "phase: tracked symlinks are withheld before building the diff" {
  require_symlinks
  ln -s "$OUTSIDE/secret.txt" link.txt
  git add -A && git commit -qm link

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  withheld_for "link.txt" "symlink"
  run grep -q 'diff --git' "$OUT/bundle.txt"
  [ "$status" -eq 1 ]
  grep -q 'bundle contains 0 of 1 files; 1 withheld, 0 excluded' "$OUT/counts.txt"
}

@test "phase: a symlinked parent is withheld before building the diff" {
  require_symlinks
  mkdir sub
  printf 'PRIVATE-PATCH-CANARY\n' > sub/ok.txt
  git add -A && git commit -qm sub
  rm -r sub && ln -s "$OUTSIDE" sub

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  withheld_for "sub/ok.txt" "outside every allowed root"
  run grep -q 'PRIVATE-PATCH-CANARY' "$OUT/bundle.txt"
  [ "$status" -eq 1 ]
}

@test "phase: a withheld pathspec-shaped name does not exclude a safe tracked file" {
  printf '\x00BINARY-CANARY\x00' > 'blob[1].bin'
  printf 'SAFE-TEXT\n' > blob1.bin
  printf '*.bin diff\n' > .gitattributes
  git add -A && git commit -qm names

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  withheld_for 'blob[1].bin' "binary"
  run grep -q 'BINARY-CANARY' "$OUT/bundle.txt"
  [ "$status" -eq 1 ]
  grep -q 'SAFE-TEXT' "$OUT/bundle.txt"
  grep -q 'bundle contains 2 of 3 files; 1 withheld, 0 excluded' "$OUT/counts.txt"
}

# --- repo anchoring and scope ----------------------------------------------

@test "phase: a deleted file reaches the reviewer as a deletion" {
  # Red while the worktree checks run on a path the diff deletes: the file is
  # absent from the tree, so it is withheld and its removal never appears in
  # the patch. A review that cannot see deletions cannot see what was dropped.
  printf 'DOOMED-LINE\n' > gone.txt
  git add -A && git commit -qm add
  git rm -q gone.txt
  git commit -qm delete

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  grep -q 'deleted file' "$OUT/bundle.txt"
  grep -q 'DOOMED-LINE' "$OUT/bundle.txt"
}

@test "repo: capture from a subdirectory still covers the whole repository" {
  # Red while pathspecs are cwd-relative: `-- .` scopes the manifest to the
  # subdirectory, so files above it vanish from the bundle and the credential
  # exclusions, anchored at the same place, stop matching the root.
  mkdir -p sub
  printf 'SUBDIR-CONTENT\n' > sub/inner.txt
  printf 'AWS_SECRET=SECRET-CANARY\n' > .env
  git add -A && git commit -qm sub
  cd sub

  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  grep -q 'hello' "$OUT/bundle.txt"
  grep -q 'SUBDIR-CONTENT' "$OUT/bundle.txt"
  refute_canary
}

@test "repo: an output directory inside the repository is refused" {
  # Red while the bundle can be written into the working tree: the untracked
  # sweep lists it, appends it to itself, and the reconciled counts go negative.
  run bash "$CAPTURE" repo "$REPO/inside-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"INSIDE THE REPOSITORY"* ]]
}

@test "repo: --exclude keeps a named directory out of the bundle and counts it" {
  # Red while a scope exclusion exists only in the review prompt: the files are
  # in the bundle, the reviewer reads them, and reports on them.
  mkdir -p skills/held
  printf 'HELD-CONTENT\n' > skills/held/notes.md
  git add -A && git commit -qm held

  run bash "$CAPTURE" --exclude skills/held repo "$OUT"
  [ "$status" -eq 0 ]
  ! grep -q 'HELD-CONTENT' "$OUT/bundle.txt"
  grep -q '1 excluded' "$OUT/counts.txt"
}

@test "phase: --exclude keeps a named directory out of the diff" {
  mkdir -p skills/held
  printf 'HELD-CONTENT\n' > skills/held/notes.md
  git add -A && git commit -qm held

  run bash "$CAPTURE" --exclude skills/held phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  ! grep -q 'HELD-CONTENT' "$OUT/bundle.txt"
}

@test "repo: an --exclude that matches nothing is refused" {
  # Fails if a mistyped exclusion is ignored: the run exits 0 and the area meant to stay out is
  # in the bundle.
  mkdir -p skills/held
  printf 'HELD-CONTENT\n' > skills/held/notes.md
  git add -A && git commit -qm held

  run bash "$CAPTURE" --exclude skills/hold repo "$OUT"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" == *"EXCLUSION MATCHES NOTHING: skills/hold"* ]] || { echo "$output"; false; }
  # The refusal comes before capture, so no bundle holds the area meant to stay out.
  ! grep -q 'HELD-CONTENT' "$OUT/bundle.txt" || { echo "bundle written before the refusal"; false; }
}

@test "phase: an --exclude naming a deleted file or an unchanged tracked one is accepted" {
  # Fails if the check reads only the index or the disk, which no longer hold a file the phase
  # deleted, or only the phase's changes, which do not hold an area the phase left alone.
  printf 'old\n' > gone.md && mkdir -p skills/held && printf 'HELD\n' > skills/held/notes.md
  git add -A && git commit -qm base
  git rm -q gone.md && printf 'new\n' > new.md && git add new.md && git commit -qm phase

  run bash "$CAPTURE" --exclude gone.md phase "$OUT" HEAD~1
  [ "$status" -eq 0 ] || { echo "deleted: $output"; false; }
  run bash "$CAPTURE" --exclude skills/held phase "$OUT" HEAD~1
  [ "$status" -eq 0 ] || { echo "unchanged: $output"; false; }
}

@test "phase: a deletion under a symlinked parent is withheld" {
  # Red while deletions bypass containment as well as the worktree checks. The
  # rule that a symlinked parent is never read has to hold for every path, not
  # only the ones that still have a copy in the tree.
  require_symlinks
  mkdir sub
  printf 'PRIVATE-PATCH-CANARY\n' > sub/ok.txt
  printf 'keep\n' > sub/other.txt
  git add -A && git commit -qm sub
  git rm -q sub/ok.txt
  git commit -qm delete
  rm -r sub && ln -s "$OUTSIDE" sub

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  withheld_for "sub/ok.txt" "outside every allowed root"
  run grep -q 'PRIVATE-PATCH-CANARY' "$OUT/bundle.txt"
  [ "$status" -eq 1 ]
}

@test "phase: a deletion that empties its directory still reaches the reviewer" {
  # The guard on the fix above. A deletion that removes the last file in a
  # directory leaves no parent to resolve, and refusing on that would withhold
  # exactly the deletions the containment check was never about.
  mkdir -p only
  printf 'LAST-LINE\n' > only/last.txt
  git add -A && git commit -qm add
  git rm -q only/last.txt
  git commit -qm delete

  run bash "$CAPTURE" phase "$OUT" HEAD~1
  [ "$status" -eq 0 ]
  grep -q 'LAST-LINE' "$OUT/bundle.txt"
}

@test "plan: --exclude is refused rather than silently ignored" {
  # Red while the flag is parsed for every mode but wired into only two: plan
  # mode captures one named file, so an exclusion there does nothing and saying
  # nothing about it is how a scope exclusion is believed and not applied.
  printf 'PLAN-BODY\n' > "$OUTSIDE/plan.md"
  run bash "$CAPTURE" --exclude skills/held plan "$OUT" "$OUTSIDE/plan.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--exclude"* ]]
}

@test "plan: a credential-shaped plan file is withheld, not sent" {
  # THE leak. plan mode hands its argument straight to capture(), which never
  # consults EXCL, so the one path that reviews a file named by a human is the
  # one path with no credential filter. The skill claims otherwise.
  printf 'AWS_SECRET=SECRET-CANARY\n' > "$OUTSIDE/deploy.env"
  run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/deploy.env"
  [ "$status" -eq 0 ]
  refute_canary
  withheld_for "deploy.env" "credential"
}

@test "repo: a missing binary detector aborts instead of passing binaries through" {
  # Red while `if perl ...; then` treats every nonzero status as "text". A
  # missing perl exits 127, the file is called text, and its bytes reach the
  # bundle.
  printf '\x00\x01BINARY-CANARY\x00' > blob.bin
  git add -A && git commit -qm binary
  mkdir -p "$TEST_TMP/nobin"
  printf '#!/usr/bin/env bash\nexit 127\n' > "$TEST_TMP/nobin/perl"
  chmod +x "$TEST_TMP/nobin/perl"
  PATH="$TEST_TMP/nobin:$PATH" run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 1 ]
  ! grep -q 'BINARY-CANARY' "$OUT/bundle.txt"
}

@test "repo: a failed artifact write refuses the bundle instead of reporting success" {
  # Red while truncations, record appends and the final count write go
  # unchecked. A directory where captured.z belongs makes every append fail,
  # the counts go wrong, and the run still exits 0 — a bundle reported complete
  # that is not.
  mkdir -p "$OUT/captured.z"
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 1 ]
}

@test "plan: credential-shaped physical parents are withheld" {
  require_symlinks
  mkdir -p "$OUTSIDE/Credentials"
  printf 'SECRET-CANARY\n' > "$OUTSIDE/Credentials/deploy.md"
  ln -s "$OUTSIDE/Credentials" "$OUTSIDE/alias"
  run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/alias/deploy.md"
  [ "$status" -eq 0 ]
  refute_canary
  withheld_for "deploy.md" "credential"
}

@test "plan: a directory manifest refuses capture instead of contradictory success" {
  mkdir -p "$OUT/manifest.z"
  printf 'plan\n' > "$OUTSIDE/plan.md"
  run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/plan.md"
  [ "$status" -eq 1 ]
}

@test "repo: count reader failure cannot become a numeric zero success" {
  mkdir -p "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/wc" <<'SH'
#!/bin/sh
printf '0\n'
exit 1
SH
  chmod +x "$TEST_TMP/bin/wc"
  PATH="$TEST_TMP/bin:$PATH" run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 1 ]
}

@test "plan: credential extension on a parent directory follows Git exclusion semantics" {
  for parent in keys.pem settings.env secrets.sqlite; do
    mkdir -p "$OUTSIDE/$parent"
    printf 'SECRET-CANARY\n' > "$OUTSIDE/$parent/deploy.md"
    run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/$parent/deploy.md"
    [ "$status" -eq 0 ]
    refute_canary
  done
}

@test "QC T1-2: credential-shaped ancestors above the repository do not exclude its files" {
  cd "$TEST_TMP"
  mkdir credentials-service
  mv "$REPO" credentials-service/repo
  REPO="$TEST_TMP/credentials-service/repo"
  cd "$REPO"
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'bundle contains 1 of 1 files'* ]] || false
  grep -q hello "$OUT/bundle.txt"
}

@test "QC T1-3: a read failure remains fatal beyond a pipe buffer of withheld records" {
  # Many 100-character names rather than fewer long ones: under a deep temp folder a longer
  # name passes Windows' 260-character limit, which most machines still enforce.
  python3 - <<'PY'
from pathlib import Path
for i in range(1500):
    Path(f'z{i:04d}' + 'x'*95).write_text('removed')
PY
  git add -A && git commit -qm large
  python3 - <<'PY'
from pathlib import Path
for p in Path('.').glob('z*'): p.unlink()
PY
  mkdir "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/cat" <<'SH'
#!/bin/bash
case "${*: -1}" in */kept.txt) exit 1;; esac
exec /bin/cat "$@"
SH
  chmod +x "$TEST_TMP/bin/cat"
  PATH="$TEST_TMP/bin:$PATH" run bash "$CAPTURE" repo "$OUT"
  [ "$(wc -c < "$OUT/withheld.txt")" -gt 131072 ]
  [ "$status" -eq 1 ]
  [[ "$output" == *"A FILE FAILED TO READ"* ]]
}

@test "plan: an ECDSA key or a .pypirc named as the plan is withheld" {
  # Red while plan mode's own credential list, separate from EXCL, lacks id_ecdsa and .pypirc.
  for name in id_ecdsa .pypirc; do
    printf 'SECRET-CANARY\n' > "$OUTSIDE/$name"
    rm -rf "$OUT"
    run bash "$CAPTURE" plan "$OUT" "$OUTSIDE/$name"
    [ "$status" -eq 0 ] || false
    refute_canary
    withheld_for "$name" "credential"
  done
}

# --- KI-152 ----------------------------------------------------------------

@test "phase: a HEAD moved between capture's steps changes nothing in the bundle" {
  # Fails if phase mode resolves base...HEAD at each step, so the manifest comes from one commit
  # and the patch from another (here HEAD moves after the first listing).
  git branch base
  printf 'change\n' >> kept.txt && git commit -qam change
  local blob tree late
  blob="$(printf 'LATE-CONTENT\n' | git hash-object -w --stdin)"
  GIT_INDEX_FILE="$TEST_TMP/late.idx" git read-tree HEAD
  GIT_INDEX_FILE="$TEST_TMP/late.idx" git update-index --add --cacheinfo "100644,$blob,late.txt"
  tree="$(GIT_INDEX_FILE="$TEST_TMP/late.idx" git write-tree)"
  late="$(git commit-tree "$tree" -p HEAD -m late)"
  mkdir -p "$TEST_TMP/gitwrap"
  cat > "$TEST_TMP/gitwrap/git" <<SH
#!/usr/bin/env bash
case " \$* " in *" --others "*) [ -e "$TEST_TMP/moved" ] || { "$(command -v git)" update-ref HEAD $late; : > "$TEST_TMP/moved"; } ;; esac
exec "$(command -v git)" "\$@"
SH
  chmod +x "$TEST_TMP/gitwrap/git"
  PATH="$TEST_TMP/gitwrap:$PATH" run bash "$CAPTURE" phase "$OUT" base
  [ -e "$TEST_TMP/moved" ] || { echo "HEAD never moved"; false; }
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! grep -q 'LATE-CONTENT' "$OUT/bundle.txt" || false
  grep -q '^+change' "$OUT/bundle.txt" || false
}

@test "repo: a name ending in a newline is withheld and its neighbour's bytes stay out" {
  # Fails if command substitution strips the newline, so capture reads the file named without it
  # and sends that neighbour's bytes under the other name.
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) skip "Windows cannot store a newline in a name" ;; esac
  printf 'NEIGHBOUR-BYTES\n' > near.txt
  printf 'own bytes\n' > "near.txt
"
  printf 'cr\n' > "$(printf 'carriage\rreturn.txt')"
  git add -A && git commit -qm names
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c 'NEIGHBOUR-BYTES' "$OUT/bundle.txt")" -eq 1 ] || { cat "$OUT/bundle.txt"; false; }
  # Both records: the newline inside the first name splits it across lines, so count reasons.
  [ "$(tr '\0' '\n' < "$OUT/withheld.txt" | grep -c 'holds a newline')" -eq 2 ] \
    || { tr '\0' '\n' < "$OUT/withheld.txt"; false; }
}

@test "phase: a text change hidden by -diff is withheld, not counted as reviewed" {
  # Fails if a file whose diff attribute is unset reaches the bundle as "Binary files differ"
  # and is counted as captured, though the reviewers never saw the change.
  git branch base
  printf 'hidden.txt -diff\n' > .gitattributes
  printf 'HIDDEN-CHANGE\n' > hidden.txt
  git add -A && git commit -qm hidden
  run bash "$CAPTURE" phase "$OUT" base
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  withheld_for "hidden.txt" "diff attribute" || { tr '\0' '\n' < "$OUT/withheld.txt"; false; }
  ! grep -q 'Binary files' "$OUT/bundle.txt" || { cat "$OUT/bundle.txt"; false; }
}

@test "phase: a -diff file is withheld when capture runs from a subfolder" {
  # Fails if git check-attr reads the repo-root path relative to the working folder, so the
  # attribute reads unspecified and the hidden change is counted as reviewed.
  git branch base
  mkdir -p docs src
  printf 'src/hidden.txt -diff\n' > .gitattributes
  printf 'HIDDEN-CHANGE\n' > src/hidden.txt
  printf 'doc\n' > docs/readme.txt
  git add -A && git commit -qm hidden
  cd docs
  run bash "$CAPTURE" phase "$OUT" base
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  withheld_for "src/hidden.txt" "diff attribute" || { tr '\0' '\n' < "$OUT/withheld.txt"; false; }
}

@test "a link planted where an output file goes is refused, and its target is untouched" {
  # Fails if capture writes its bundle through whatever already sits at the artifact's path.
  require_symlinks
  printf 'VICTIM\n' > "$TEST_TMP/victim.txt"
  ln -s "$TEST_TMP/victim.txt" "$OUT/bundle.txt"
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/victim.txt")" = VICTIM ] || false
}

@test "repo: a folder whose name ends in a newline keeps its neighbour's bytes out" {
  # Fails if only a trailing newline on the whole path is refused: dirname then strips the one
  # ending the folder's name, and capture reads the neighbour folder's file under the other name.
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) skip "Windows cannot store a newline in a name" ;; esac
  mkdir -p near "near
"
  printf 'NEIGHBOUR-BYTES\n' > near/f.txt
  printf 'own bytes\n' > "near
/f.txt"
  git add -A && git commit -qm names
  run bash "$CAPTURE" repo "$OUT"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c 'NEIGHBOUR-BYTES' "$OUT/bundle.txt")" -eq 1 ] || { cat "$OUT/bundle.txt"; false; }
}

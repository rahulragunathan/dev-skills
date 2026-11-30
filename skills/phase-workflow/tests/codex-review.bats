#!/usr/bin/env bats
#
# codex-review.sh, the correctness pass §3 step 2 runs in Codex. A fake `codex` on PATH records
# where and how it ran, so no model session runs. Every test names what turns it red.

setup() {
  export TEST_TMP="$(mktemp -d)"
  export SCRIPT="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)/codex-review.sh"
  export REPO="$TEST_TMP/repo with space"
  mkdir -p "$REPO" "$TEST_TMP/bin"
  cd "$REPO"
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name Test
  printf 'base\n' > README.md
  git add -A && git commit -qm base
  export BASE="$(git rev-parse HEAD)"
  printf 'def add(a, b):\n    return a + b\n' > calc.py
  git add -A && git commit -qm calc
  export HEAD_SHA="$(git rev-parse HEAD)"
  printf 'uncommitted\n' > calc.py   # the review must not see the working tree
  # The fake writes what it saw, then answers with FAKE_ANSWER (nothing when unset).
  cat > "$TEST_TMP/bin/codex" <<EOF
#!/bin/sh
{ printf 'args:'; printf ' %s' "\$@"; printf '\n'
  printf 'head: %s\n' "\$(git rev-parse HEAD)"
  printf 'calc: %s\n' "\$(head -1 calc.py)"
  printf 'pwd: %s\n' "\$PWD"; } > "$TEST_TMP/seen"
[ -n "\${FAKE_ANSWER:-}" ] && printf '%s\n' "\$FAKE_ANSWER"
exit \${FAKE_RC:-0}
EOF
  chmod +x "$TEST_TMP/bin/codex"
  export PATH="$TEST_TMP/bin:$PATH"
}

teardown() { [ -n "${TEST_TMP:-}" ] && rm -rf "$TEST_TMP"; }

review() {
  run bash "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --model gpt-x:high --out "$TEST_TMP/out.txt"
}

@test "codex review: reviews the committed head against the base, read-only, at the named model" {
  # Fails if the review runs on the working tree, at another commit, without --base, without the
  # read-only sandbox, or at a model and effort other than the ones passed.
  FAKE_ANSWER="No findings." review
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "head: $HEAD_SHA" "$TEST_TMP/seen"
  grep -qF 'calc: def add(a, b):' "$TEST_TMP/seen"
  grep -qF -- "--base $BASE" "$TEST_TMP/seen"
  grep -qF 'sandbox_mode="read-only"' "$TEST_TMP/seen"
  grep -qF 'model="gpt-x"' "$TEST_TMP/seen"
  grep -qF 'model_reasoning_effort="high"' "$TEST_TMP/seen"
  [ "$(cat "$TEST_TMP/out.txt")" = "No findings." ]
}

@test "codex review: an empty answer is a failed pass, never a clean one" {
  # Fails if a run that printed nothing leaves an output file or exits 0.
  review
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"FAILED"* ]] || false
  [ ! -e "$TEST_TMP/out.txt" ]
}

@test "codex review: a non-zero exit is a failed pass even with output" {
  # Fails if a run that exited non-zero is recorded as completed.
  FAKE_ANSWER="partial" FAKE_RC=3 review
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/out.txt" ]
}

@test "codex review: the review tree is removed afterwards" {
  # Fails if the clone the review ran in is left behind.
  FAKE_ANSWER="No findings." review
  [ "$status" -eq 0 ] || false
  tree="$(sed -n 's/^pwd: //p' "$TEST_TMP/seen")"
  [ ! -e "$tree" ]
  [ "$(git -C "$REPO" worktree list | wc -l | tr -d ' ')" = 1 ]
}

@test "codex review: a base that is not a commit stops before codex runs" {
  # Fails if an unresolvable --base reaches codex.
  run bash "$SCRIPT" --base no-such-ref --head "$HEAD_SHA" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/seen" ]
}

@test "codex review: nothing is written inside the repository's .git" {
  # Fails if the review tree is a git worktree, whose metadata lives in .git/worktrees, which
  # Codex's workspace-write sandbox does not let a command create.
  chmod -R a-w "$REPO/.git"
  FAKE_ANSWER="No findings." review
  chmod -R u+w "$REPO/.git"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$REPO/.git/worktrees" ]
}

@test "codex review: the log sits beside an --out with no extension, under a dotted folder" {
  # Fails if the log path strips a dot from a parent folder, landing the log elsewhere.
  mkdir -p "$TEST_TMP/review.d"
  FAKE_ANSWER="No findings." run bash "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --model gpt-x:high --out "$TEST_TMP/review.d/out"
  [ "$status" -eq 0 ] || false
  [ -e "$TEST_TMP/review.d/out.log" ]
  [ ! -e "$TEST_TMP/review.log" ]
}

#!/usr/bin/env bats
#
# codex-review.sh, the correctness pass §3 step 2 runs in Codex. A fake `codex` on PATH records
# where and how it ran, so no model session runs. Every test names what turns it red.

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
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

@test "codex review: a blank answer is a failed pass" {
  # Fails if a run that printed only whitespace is recorded as completed.
  FAKE_ANSWER=" " review
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/out.txt" ]
}

@test "codex review: a folder given as --out is refused" {
  # Fails if the answer is moved into a folder named by --out and reported as written there.
  mkdir "$TEST_TMP/out.txt"
  FAKE_ANSWER="No findings." review
  [ "$status" -eq 1 ] || false
  [ -z "$(ls -A "$TEST_TMP/out.txt")" ]
}

@test "codex review: the requested commits are resolved once, in the source repository" {
  # Fails if the review checks out the current HEAD rather than --head, or passes Codex a
  # symbolic base that resolves differently inside the clone.
  printf 'later\n' > later.txt; git add later.txt; git commit -qm later
  FAKE_ANSWER="No findings." run bash "$SCRIPT" --base "HEAD~2" --head "HEAD~1" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qF "head: $HEAD_SHA" "$TEST_TMP/seen"
  grep -qF -- "--base $BASE" "$TEST_TMP/seen"
}

@test "codex review: a committed symlink is not a live link in the review tree" {
  # Fails if a symlink in the candidate lets the reviewer read a file outside the repository.
  printf 'secret\n' > "$TEST_TMP/outside.txt"
  ln -s "$TEST_TMP/outside.txt" link.txt; git add link.txt; git commit -qm link
  printf '#!/bin/sh\nif [ -L link.txt ]; then echo LIVE-LINK; elif [ -f link.txt ]; then echo inert; else echo MISSING; fi > "%s/link-state"\necho "No findings."\n' "$TEST_TMP" > "$TEST_TMP/bin/codex"
  run bash "$SCRIPT" --base "$BASE" --head "$(git rev-parse HEAD)" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/link-state")" = inert ]
}

@test "codex review: a failed retry leaves no earlier answer at --out" {
  # Fails if a run that stops early keeps the previous attempt's answer under the output name.
  printf 'old answer\n' > "$TEST_TMP/out.txt"
  run bash "$SCRIPT" --base no-such-ref --head "$HEAD_SHA" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/out.txt" ]
}

@test "codex review: git config from the environment cannot make a symlink live again" {
  # Fails if GIT_CONFIG_PARAMETERS or GIT_CONFIG_COUNT, which outrank the clone's own config,
  # turn core.symlinks back on for the review checkout.
  printf 'secret\n' > "$TEST_TMP/outside.txt"
  ln -s "$TEST_TMP/outside.txt" link.txt; git add link.txt; git commit -qm link
  printf '#!/bin/sh\nif [ -L link.txt ]; then echo LIVE-LINK; elif [ -f link.txt ]; then echo inert; else echo MISSING; fi >> "%s/link-state"\necho "No findings."\n' "$TEST_TMP" > "$TEST_TMP/bin/codex"
  GIT_CONFIG_PARAMETERS="'core.symlinks=true'" run bash "$SCRIPT" --base "$BASE" --head "$(git rev-parse HEAD)" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.symlinks GIT_CONFIG_VALUE_0=true \
    run bash "$SCRIPT" --base "$BASE" --head "$(git rev-parse HEAD)" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/link-state")" = "$(printf 'inert\ninert')" ]
}

@test "codex review: a filter from the environment's git config does not run at checkout" {
  # Fails if git_isolated keeps GIT_CONFIG_PARAMETERS, so a smudge filter it names runs during the
  # checkout: the checkout's own -c settings cannot mask a key they do not set.
  printf '*.dat filter=probe\n' > .gitattributes; printf 'x\n' > f.dat
  git add .gitattributes f.dat; git commit -qm filter
  FAKE_ANSWER="No findings." GIT_CONFIG_PARAMETERS="'filter.probe.smudge=touch $TEST_TMP/SMUDGED; cat' 'filter.probe.required=false'" \
    run bash "$SCRIPT" --base "$BASE" --head "$(git rev-parse HEAD)" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ ! -e "$TEST_TMP/SMUDGED" ]
}

@test "codex review: the reviewer's git sees neither the environment's nor the global config" {
  # Fails if codex inherits GIT_CONFIG_PARAMETERS or the user's global config, where a setting
  # such as core.fsmonitor runs a command on its git calls.
  printf '[core]\n\tfsmonitor = /nonexistent-monitor\n' > "$TEST_TMP/global.gitconfig"
  printf '#!/bin/sh\n{ printf "params=%%s\\n" "${GIT_CONFIG_PARAMETERS:-}"; printf "fsmonitor=%%s\\n" "$(git config --get core.fsmonitor)"; } > "%s/codex-env"\necho "No findings."\n' "$TEST_TMP" > "$TEST_TMP/bin/codex"
  GIT_CONFIG_GLOBAL="$TEST_TMP/global.gitconfig" GIT_CONFIG_PARAMETERS="'core.fsmonitor=/also-not'" \
    run bash "$SCRIPT" --base "$BASE" --head "$HEAD_SHA" --model gpt-x:high --out "$TEST_TMP/out.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/codex-env")" = "$(printf 'params=\nfsmonitor=')" ]
}

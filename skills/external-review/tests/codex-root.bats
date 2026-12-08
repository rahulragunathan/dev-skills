#!/usr/bin/env bats
#
# The pruned worktree Codex is rooted at. Every test names the condition that
# turns it red.
#
# The canary is EXCLUDED-CONTENT: material from a skill that is out of scope
# for the review. Codex reads the tree it is rooted at, so if that string is
# reachable from the worktree, the exclusion is prose again and the reviewer
# will report on code nobody is about to touch.

load helpers/setup

# codex-loop.sh runs codex through deadline.py, which runs native programs only, so on Windows
# the fake codex also gets a console-script .exe (helpers/native-fakes.py). Built once per file.
setup_file() {
  export NATIVE=""   # never an inherited value: teardown_file removes what it names
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) return 0 ;; esac
  export NATIVE="$(mktemp -d)"
  python3 -I -X utf8 "$BATS_TEST_DIRNAME/helpers/native-fakes.py" "$NATIVE/fakes" codex >/dev/null
}

teardown_file() { [ -z "${NATIVE:-}" ] || rm -rf "$NATIVE"; }

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  setup_capture_env
  export ROOT="$TEST_TMP/root"
  export CODEX_ROOT="$BATS_TEST_DIRNAME/../codex-root.sh"
  mkdir -p skills/held skills/kept
  printf 'EXCLUDED-CONTENT\n' > skills/held/SKILL.md
  printf 'IN-SCOPE-CONTENT\n' > skills/kept/SKILL.md
  printf 'readme\n' > README.md
  git add -A && git commit -qm base
}

# write_invoke_script <rungs> <destination> [codex body]: a script that runs codex-loop.sh, copied
# beside a preflight.sh under $TEST_TMP/plugin (fake_confirmation replaces the default one), with
# a rung file and a fake codex on PATH whose body sees codex's arguments as $1.. (the model is $8).
write_invoke_script() {
  local er="$TEST_TMP/plugin/skills/external-review"
  mkdir -p "$er" "$TEST_TMP/cbin"
  cp "$(dirname "$CODEX_ROOT")"/{codex-loop.sh,rungs.py,deadline.py} "$er/"
  [ -f "$er/preflight.sh" ] || printf '#!/bin/bash\nexit 1\n' > "$er/preflight.sh"
  printf 'codex %s\ngemini \n' "$1" > "$TEST_TMP/rungs"
  printf 'prompt\n' > "$TEST_TMP/prompt.txt"
  local body='printf "%s\n" "$@" > "$ARGS"; while [ "$1" != -o ]; do shift; done; echo "No findings." > "$2";'
  [ -z "${3:-}" ] || body="$3"
  printf '#!/usr/bin/env bash\nf() { %s }\nf "$@"\n' "$body" > "$TEST_TMP/cbin/codex"; chmod +x "$TEST_TMP/cbin/codex"
  if [ -n "${NATIVE:-}" ]; then
    cp "$NATIVE/fakes/bin/codex.exe" "$TEST_TMP/cbin/"
    FAKE_BASH="$(cygpath -w "$(command -v bash)")"; export FAKE_BASH
  fi
  export FAKE_BIN="$TEST_TMP/cbin"
  printf 'PATH="%s:$PATH" bash "%s/codex-loop.sh" --scratchpad "%s" --root "%s" --mode phase --pass 1 --chunk 1 --attempt 1 --prompt-file "%s/prompt.txt"\n' \
    "$TEST_TMP/cbin" "$er" "$TEST_TMP" "$ROOT" "$TEST_TMP" > "$2"
}


teardown() { teardown_capture_env; }

@test "the pruned root holds the in-scope files" {
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  grep -q 'IN-SCOPE-CONTENT' "$ROOT/skills/kept/SKILL.md"
  grep -q 'readme' "$ROOT/README.md"
}

@test "an excluded directory is not reachable from the pruned root" {
  # THE test. Red while the exclusion is only a sentence in the prompt: Codex
  # is rooted here and reads whatever is on disk.
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/skills/held" ]
  run grep -rq 'EXCLUDED-CONTENT' "$ROOT"
  [ "$status" -ne 0 ]
}

@test "the excluded directory is untouched in the real repository" {
  # Red if the prune runs against the working tree instead of the worktree:
  # a review would delete the skill it was told not to look at.
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  grep -q 'EXCLUDED-CONTENT' "$REPO/skills/held/SKILL.md"
  [ -z "$(git -C "$REPO" status --porcelain)" ]
}

@test "several exclusions are all pruned" {
  printf 'EXCLUDED-CONTENT\n' > skills/kept/other.md
  git add -A && git commit -qm more
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held --exclude skills/kept/other.md
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/skills/held" ]
  [ ! -e "$ROOT/skills/kept/other.md" ]
  grep -q 'IN-SCOPE-CONTENT' "$ROOT/skills/kept/SKILL.md"
}

@test "an exclusion that matches nothing is refused" {
  # Red while a typo'd path is accepted: the caller believes an area was pruned
  # and the reviewer reads all of it.
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/no-such-skill
  [ "$status" -eq 1 ]
  [[ "$output" == *"no-such-skill"* ]]
}

@test "a dirty tree is refused rather than reviewed as HEAD" {
  # The worktree is built from HEAD, so uncommitted work is invisible to the
  # reviewer. Say so instead of silently reviewing something else.
  printf 'UNCOMMITTED\n' >> README.md
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 1 ]
  [[ "$output" == *"DIRTY"* ]] || false
  grep -q 'UNCOMMITTED' "$REPO/README.md"
}

@test "an existing target directory is refused" {
  mkdir -p "$ROOT"
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 1 ]
}

@test "an excluded path is not reachable through git either" {
  # THE claim that was false. A linked worktree shares the object database, so
  # `git show HEAD:<excluded>` returned the file whose files had been deleted.
  # Filesystem absence is not unreadability while the objects are still there.
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  run git -C "$ROOT" show "HEAD:skills/held/SKILL.md"
  [ "$status" -ne 0 ]
  run bash -c "git -C '$ROOT' log --all -p 2>/dev/null | grep -c EXCLUDED-CONTENT || true"
  [[ "$output" == "0" ]]
}

@test "the in-scope history is still available to the reviewer" {
  # The exclusion must not cost the reviewer everything else. Red if the fix
  # throws away the whole repository rather than the excluded paths.
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  grep -q 'IN-SCOPE-CONTENT' "$ROOT/skills/kept/SKILL.md"
}

@test "export inside the source repository is refused before exposing parent history" {
  run bash "$CODEX_ROOT" "$REPO/export" --exclude skills/held
  [ "$status" -eq 1 ]
  [[ "$output" == *"ENCLOSING REPOSITORY"* ]] || false
  [ ! -e "$REPO/export/README.md" ]
}

@test "export through a symlink into another repository is refused" {
  require_symlinks
  mkdir "$TEST_TMP/other"
  git -C "$TEST_TMP/other" init -q
  ln -s "$TEST_TMP/other" "$TEST_TMP/alias"
  run bash "$CODEX_ROOT" "$TEST_TMP/alias/nested/export" --exclude skills/held
  [ "$status" -eq 1 ]
  [[ "$output" == *"ENCLOSING REPOSITORY"* ]]
}

@test "adversarial: export from a subdirectory still contains the whole root" {
  cd skills/kept
  run bash "$CODEX_ROOT" "$ROOT"
  [ "$status" -eq 0 ]
  cmp "$ROOT/README.md" "$REPO/README.md"
}

@test "adversarial: archive attributes cannot silently omit or substitute tracked bytes" {
  printf 'README.md export-ignore\nskills/kept/SKILL.md export-subst\n' > .gitattributes
  printf '$Format:%%H$\n' > skills/kept/SKILL.md
  git add -A && git commit -qm attributes
  run bash "$CODEX_ROOT" "$ROOT"
  [ "$status" -eq 0 ]
  cmp "$ROOT/README.md" "$REPO/README.md"
  cmp "$ROOT/skills/kept/SKILL.md" "$REPO/skills/kept/SKILL.md"
}

@test "adversarial: surviving export links cannot reach an excluded source" {
  require_symlinks
  ln -s "$REPO/skills/held" alias
  git add alias && git commit -qm alias
  run bash "$CODEX_ROOT" "$ROOT" --exclude skills/held
  [ "$status" -eq 0 ]
  [ ! -L "$ROOT/alias" ]
  [ ! -e "$ROOT/alias/SKILL.md" ]
  grep -q IN-SCOPE-CONTENT "$ROOT/skills/kept/SKILL.md"
}

@test "adversarial: failed status refuses export before creating a destination" {
  local real_git; real_git="$(command -v git)"
  mkdir "$TEST_TMP/bin"
  printf '#!/bin/bash\n[ "$1" != status ] || exit 128\nexec "%s" "$@"\n' "$real_git" > "$TEST_TMP/bin/git"
  chmod +x "$TEST_TMP/bin/git"
  PATH="$TEST_TMP/bin:$PATH" run bash "$CODEX_ROOT" "$ROOT"
  [ "$status" -eq 1 ]
  [ ! -e "$ROOT" ]
}

@test "adversarial: documented Codex loop uses the prepared root and export flag" {
  write_invoke_script 'fixture-model' "$TEST_TMP/invoke.sh"
  ARGS="$TEST_TMP/args" run bash "$TEST_TMP/invoke.sh"
  [ "$status" -eq 0 ]
  # codex is native: on Windows the loop hands it the root as C:/..., the form it reads.
  local want="$ROOT"; [ -z "${NATIVE:-}" ] || want="$(cygpath -m "$ROOT")"
  [ "$(grep -A1 -x -- '-C' "$TEST_TMP/args" | sed -n 2p)" = "$want" ] || { cat "$TEST_TMP/args"; false; }
  grep -qx -- '--skip-git-repo-check' "$TEST_TMP/args"
}

@test "recheck: explicitly excluding an omitted link still produces a usable root" {
  require_symlinks
  ln -s "$REPO/skills/held" alias
  git add alias && git commit -qm link
  run bash "$CODEX_ROOT" "$ROOT" --exclude alias --exclude skills/held
  [ "$status" -eq 0 ]
  [ ! -L "$ROOT/alias" ]
  [ ! -e "$ROOT/skills/held" ]
  grep -q IN-SCOPE-CONTENT "$ROOT/skills/kept/SKILL.md"
}

@test "QC T2-6: command substitution leaves refusal visible on stderr and root empty" {
  echo dirty >> README.md
  run bash -c 'root=$(bash "$CODEX_ROOT" "$ROOT" 2> "$TEST_TMP/error"); rc=$?; [ "$rc" = 1 ] && [ -z "$root" ] && grep -q "TREE IS DIRTY" "$TEST_TMP/error"'
  [ "$status" -eq 0 ]
}

# ---------------------------------------------------------------------------
# The Codex ladder emits (slug, effort) rungs.
#
# These run the documented codex_ladder() function itself, with HOME pointed at
# a fixture cache, so the wiring from SKILL.md to codex-ladder.py is covered as
# well as the ranking that tests/codex-ladder.bats pins.
# ---------------------------------------------------------------------------

# codex_rungs <discovery flags...>: run discovery.sh on $TEST_TMP/home's cache, with agy faked
# out (it lists nothing), and print the rung file's codex line without its label.
codex_rungs() {
  mkdir -p "$TEST_TMP/abin"
  printf '#!/bin/sh\nexit 1\n' > "$TEST_TMP/abin/agy"; chmod +x "$TEST_TMP/abin/agy"
  HOME="$TEST_TMP/home" PATH="$TEST_TMP/abin:$PATH" bash "$(dirname "$CAPTURE")/discovery.sh" \
    --scratchpad "$TEST_TMP/sp" "$@" >/dev/null || return
  sed -n 's/^codex //p' "$TEST_TMP/sp/rungs"
}

# Fails if discovery ranks by the cache's priority, OpenAI's default pick, instead of calling
# codex-ladder.py, or if a rung omits its effort.
@test "the documented ladder ranks family over the cache's priority" {
  mkdir -p "$TEST_TMP/home/.codex"
  cat > "$TEST_TMP/home/.codex/models_cache.json" <<'JSON'
{"models":[
 {"slug":"gpt-6-sol","visibility":"list","priority":1,"default_reasoning_level":"low",
  "supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"max"}]},
 {"slug":"gpt-6-astra","visibility":"list","priority":2,"default_reasoning_level":"low",
  "supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"max"}]}]}
JSON
  run codex_rungs --codex-strongest
  [ "$status" -eq 0 ] || false
  [ "$output" = "gpt-6-astra:high gpt-6-sol:high" ]
}

# Fails if `ultra` is offered as a rung. It delegates tasks automatically, so
# the diff may not come from the model recorded against it.
@test "ultra is never selected as a rung" {
  mkdir -p "$TEST_TMP/home/.codex"
  cat > "$TEST_TMP/home/.codex/models_cache.json" <<'JSON'
{"models":[{"slug":"gpt-6-sol","visibility":"list","priority":1,"default_reasoning_level":"low",
 "supported_reasoning_levels":[{"effort":"low"},{"effort":"ultra"}]}]}
JSON
  run codex_rungs
  [ "$status" -eq 0 ] || false
  [ -z "$output" ]
}

# Fails if the documented invocation loop passes a slug:effort rung straight to
# `-m`. The loop above this one stubs the ladder with a bare `fixture-model`,
# so the pair-splitting branch never runs there and the rung format added for
# the ladder had no test reaching it.
@test "adversarial: the documented Codex loop splits a slug:effort rung" {
  write_invoke_script 'fixture-model:medium' "$TEST_TMP/invoke.sh"
  ARGS="$TEST_TMP/args2" run bash "$TEST_TMP/invoke.sh"
  [ "$status" -eq 0 ]
  python3 - "$TEST_TMP/args2" <<'PY'
import pathlib,sys
args=pathlib.Path(sys.argv[1]).read_text().splitlines()
# -m carries the slug alone; the pair is not a model id
assert args[args.index('-m')+1] == 'fixture-model', args
assert 'fixture-model:medium' not in args, args
# and the rung's effort reaches the invocation, not a hardcoded high
assert 'model_reasoning_effort=medium' in args, args
assert 'model_reasoning_effort=high' not in args, args
PY
}

# Fails if the loop reads its availability verdict from the whole log. Codex
# writes the prompt and its transcript to stderr, so a run killed mid-review
# whose material quotes "not supported" or "entitle" was taken for an
# unavailable model and the next rung started (pass 1 of 2.1.0's review).
@test "a failed run whose transcript quotes an availability phrase does not downshift" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; echo "user"; echo "quoted: model is not supported, entitlement error" >&2; return 143;'
  run bash "$TEST_TMP/invoke.sh"
  [ "$(cat "$TEST_TMP/models")" = "first" ] || false
  [[ "$output" == *"not availability"* ]]
}

# Fails if a real availability error, an ERROR: line, stops downshifting.
@test "an ERROR line naming an unsupported model moves to the next rung" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; if [ "${8}" = first ]; then echo "ERROR: The '"'"'first'"'"' model is not supported when using Codex with a ChatGPT account." >&2; return 1; fi; while [ "$1" != -o ]; do shift; done; echo "No findings." > "$2";'
  fake_confirmation UNAVAILABLE   # the probe confirms the refusal
  run bash "$TEST_TMP/invoke.sh"
  [ "$(tr '\n' ' ' < "$TEST_TMP/models")" = "first second " ]
}

# Fails if a quoted ERROR: line in the material under review, early in the
# transcript, still drives a downshift when the run later dies.
@test "an ERROR line quoted mid-transcript does not downshift" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; { echo "user"; echo "ERROR: The x model is not supported"; for i in 1 2 3 4 5 6 7 8; do echo "transcript line $i"; done; } >&2; return 143;'
  run bash "$TEST_TMP/invoke.sh"
  [ "$(cat "$TEST_TMP/models")" = "first" ]
}

# Fails if the loop's bare command aborts under errexit before it can classify
# an availability failure and move to the next rung.
@test "the documented Codex loop still downshifts under errexit" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; if [ "${8}" = first ]; then echo "ERROR: The first model is not supported when using Codex with a ChatGPT account." >&2; return 1; fi; while [ "$1" != -o ]; do shift; done; echo "No findings." > "$2";'
  fake_confirmation UNAVAILABLE   # the probe confirms the refusal
  run bash -e "$TEST_TMP/invoke.sh"
  [ "$(tr '\n' ' ' < "$TEST_TMP/models")" = "first second " ]
}

# Fails if a quoted ERROR: line about another model, at the very end of a
# failed run's log, moves the loop to the next rung.
@test "a quoted ERROR line about another model at the end of the log does not downshift" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; { echo "transcript"; echo "ERROR: The gpt-x model is not supported"; } >&2; return 1;'
  run bash "$TEST_TMP/invoke.sh"
  [ "$(cat "$TEST_TMP/models")" = "first" ]
}

# Fails if a real refusal of this rung's own model, followed by more log lines,
# is missed because only the last lines are read.
@test "a refusal naming this rung's model downshifts even with lines after it" {
  write_invoke_script 'first:high second:high' "$TEST_TMP/invoke.sh" \
    'echo "${8}" >> "$TEST_TMP/models"; if [ "${8}" = first ]; then { echo "ERROR: The '"'"'first'"'"' model is not supported when using Codex with a ChatGPT account."; for i in 1 2 3 4 5 6; do echo "shutdown $i"; done; } >&2; return 1; fi; while [ "$1" != -o ]; do shift; done; echo "No findings." > "$2";'
  fake_confirmation UNAVAILABLE   # the probe confirms the refusal
  run bash "$TEST_TMP/invoke.sh"
  [ "$(tr '\n' ' ' < "$TEST_TMP/models")" = "first second " ]
}

# --- the loop walks each rung (KI-74) ----------------------------------------
# codex-loop.sh runs under bash, which splits the rung line into one model per word.

# fake_confirmation <status>: a preflight.sh under $TEST_TMP/plugin that answers
# every Codex probe with <status>, as preflight's own row, and logs its arguments.
fake_confirmation() {
  mkdir -p "$TEST_TMP/plugin/skills/external-review"
  cat > "$TEST_TMP/plugin/skills/external-review/preflight.sh" <<SH
#!/bin/bash
printf '%s\\n' "\$*" >> "$TEST_TMP/probes"
while [ "\$1" != --codex-model ]; do shift; done
printf '%-8s %-24s %s\\n' codex "\$2" "$1"
printf '%-8s %-24s %s\\n' gemini — "UNAVAILABLE — no discovered candidates supplied"
exit 1
SH
}

# codex_rungs_in <shell>: three rungs, the first two refused by name.
codex_rungs_in() {
  cat > "$TEST_TMP/fake-codex" <<'SH'
#!/bin/bash
while [ "$1" != -m ]; do shift; done; model="$2"
printf '%s\n' "$model" >> "$TEST_TMP/models"
if [ "$model" = m3 ]; then
  while [ "$1" != -o ]; do shift; done; echo "No findings." > "$2"; exit 0
fi
echo "ERROR: The '$model' model is not supported when using Codex" >&2; exit 1
SH
  chmod +x "$TEST_TMP/fake-codex"
  fake_confirmation UNAVAILABLE
  write_invoke_script 'm1:high m2:high m3:high' "$TEST_TMP/invoke.sh" '"$TEST_TMP/fake-codex" "$@";'
  run "$@" "$TEST_TMP/invoke.sh"
  [ "$(cat "$TEST_TMP/models")" = "$(printf 'm1\nm2\nm3')" ]
}

@test "bash: the documented Codex loop tries each rung in turn" {
  # Fails if the loop does not walk the rungs one model at a time under bash.
  codex_rungs_in bash
}

# --- KI-63: a quoted refusal is confirmed before the loop downshifts ---------

# quoted_refusal <probe status>: m1's run fails for another reason, its log
# quoting a refusal of m1; the confirmation probe answers <probe status>.
quoted_refusal() {
  cat > "$TEST_TMP/fake-codex" <<'SH'
#!/bin/bash
while [ "$1" != -m ]; do shift; done; printf '%s\n' "$2" >> "$TEST_TMP/models"
echo "reviewing: the earlier log said"
echo "ERROR: The 'm1' model is not supported when using Codex"
echo "ERROR: stream disconnected before completion" >&2; exit 1
SH
  chmod +x "$TEST_TMP/fake-codex"
  fake_confirmation "$1"
  write_invoke_script 'm1:high m2:high' "$TEST_TMP/invoke.sh" '"$TEST_TMP/fake-codex" "$@";'
  run bash "$TEST_TMP/invoke.sh"
}

@test "a quoted refusal does not downshift when the probe answers" {
  # Fails if material quoting a refusal of the same model moves the review to a weaker one (KI-63).
  quoted_refusal READY
  [ "$(cat "$TEST_TMP/models")" = m1 ] || false
  [ "$(wc -l < "$TEST_TMP/probes" | tr -d ' ')" = 1 ] || false
  grep -q -- "--codex-model m1:high" "$TEST_TMP/probes" || false
  grep -q -- "--root $ROOT" "$TEST_TMP/probes" || false
  [[ "$output" == *"did not confirm it unavailable (READY)"* ]]
}

@test "a probe timeout does not downshift" {
  # Fails if an inconclusive probe is read as unavailable.
  quoted_refusal "TIMEOUT — inconclusive"
  [ "$(cat "$TEST_TMP/models")" = m1 ]
}

@test "a refusal the probe confirms downshifts" {
  # Control: a real refusal still moves to the next rung.
  quoted_refusal UNAVAILABLE
  [ "$(cat "$TEST_TMP/models")" = "$(printf 'm1\nm2')" ]
}

#!/usr/bin/env bash
# smoke-matrix.sh — install this plugin in one agent tool and check its skills run there.
#
#   bash tests/smoke-matrix.sh claude|codex|agy [--ref BRANCH] [--with-review]
#
# Claude Code loads a disposable snapshot of the checked-out commit with --plugin-dir. Codex and
# Antigravity install from GitHub, as a user would, at BRANCH (default: the checked-out branch, which must be pushed). One agent
# session then follows the skills in a fixture repository, at a path with a space, and writes each
# step's exit code to a file; this script checks those files, so the result does not depend on
# reading the agent's prose. Those files are the agent's own report, though: the script cannot see
# that the commands ran, or from which folder (KI-168). It reruns the roadmap and name checks
# itself and compares exit codes, which catches a code that differs from the helper's own.
# --with-review also runs the tool's §3 step 2 correctness route.
#
# It runs a model session and changes the tool's plugin list, so it is not part of the test
# suite: run it before marking a PR ready (AGENTS.md). The test install is removed at
# the end. Exit 0 when every check passed, 1 when one failed, 64 on usage.

set -uo pipefail

usage() { echo "usage: smoke-matrix.sh claude|codex|agy [--ref BRANCH] [--with-review]" >&2; exit 64; }
TOOL="${1:-}"; shift || true
REF="" REVIEW=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ref) case "${2-}" in ''|-*) usage ;; esac; REF="$2"; shift 2 ;;
    --with-review) REVIEW=1; shift ;;
    *) usage ;;
  esac
done
case "$TOOL" in claude|codex|agy) ;; *) usage ;; esac

CHECKOUT="$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
REPO_URL="https://github.com/rahulragunathan/dev-skills"
REF="${REF:-$(git -C "$CHECKOUT" symbolic-ref --quiet --short HEAD)}"
[ -n "$REF" ] || { echo "no branch checked out: pass --ref BRANCH (a pushed branch)" >&2; exit 64; }
# Every tool tests one commit: the checkout, clean, at the tip of the pushed branch.
TESTED="$(git -C "$CHECKOUT" rev-parse HEAD)" || exit 1
[ -z "$(git -C "$CHECKOUT" status --porcelain)" ] || { echo "the checkout has uncommitted changes; commit and push first" >&2; exit 1; }
# Checked against the repository the tools install from, not the checkout's origin.
REMOTE="$(git ls-remote "$REPO_URL" "refs/heads/$REF")" || { echo "cannot read $REPO_URL" >&2; exit 1; }
REMOTE="${REMOTE%%[[:space:]]*}"
[ "$REMOTE" = "$TESTED" ] || { echo "$REPO_URL's $REF (${REMOTE:-absent}) is not the checkout's HEAD ($TESTED); push first" >&2; exit 1; }
# The test install uses the real name, so a real install would be removed with it: refuse instead.
# A plugin list that cannot be read counts as installed: refuse rather than guess. An empty
# one, read without error, is a clean profile.
case "$TOOL" in
  codex) list="$(codex plugin list 2>/dev/null && codex plugin marketplace list 2>/dev/null)" \
           && ! printf '%s\n' "$list" | grep -E "^dev-skills@dev-skills([[:space:]]|$)|^dev-skills([[:space:]]|$)" >/dev/null \
           || { echo "dev-skills may already be installed in Codex (or its plugin list is unreadable); remove it first" >&2; exit 1; } ;;
  agy) list="$(agy plugin list 2>/dev/null)" && ! printf '%s\n' "$list" | grep "^- dev-skills " >/dev/null \
         || { echo "dev-skills may already be installed in Antigravity (or its plugin list is unreadable); remove it first" >&2; exit 1; } ;;
esac
WORK="$(mktemp -d "${TMPDIR:-/tmp}/smoke matrix.XXXXXX")" && [ -d "$WORK" ] || { echo "cannot create a temporary folder" >&2; exit 1; }
FIX="$WORK/fixture repo"
OUT="$FIX/smoke"

# --- fixture: a small repository with roadmap files and two commits -------------------------
mkdir -p "$FIX/docs" "$OUT"
git -C "$FIX" init -q -b main
for f in README.md AGENTS.md CHANGELOG.md docs/ARCHITECTURE.md; do printf '# %s\n' "$f" > "$FIX/$f"; done
python3 -I "$CHECKOUT/skills/project-docs/roadmap.py" --docs "$FIX/docs" init >/dev/null
printf 'smoke/\n' > "$FIX/.gitignore"
git -C "$FIX" add -A && git -C "$FIX" -c user.email=s@example.invalid -c user.name=s commit -qm base
printf 'def add(a, b):\n    return a + b\n' > "$FIX/calc.py"
git -C "$FIX" add -A && git -C "$FIX" -c user.email=s@example.invalid -c user.name=s commit -qm "add calc"

# --- install ---------------------------------------------------------------------------------
uninstall() {
  local rc=0
  case "$TOOL" in
    codex) codex plugin remove dev-skills@dev-skills >/dev/null 2>&1 || rc=1
           codex plugin marketplace remove dev-skills >/dev/null 2>&1 || rc=1 ;;
    agy) agy plugin uninstall dev-skills >/dev/null 2>&1 || rc=1 ;;
  esac
  [ "$rc" = 0 ] || echo "FAIL the test install was not fully removed; check the tool's plugin list"
  return "$rc"
}
# On an early exit, clean up; the normal end calls uninstall itself and counts its result.
trap uninstall EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
case "$TOOL" in
  codex) codex plugin marketplace add rahulragunathan/dev-skills --ref "$REF" >/dev/null \
           && codex plugin add dev-skills@dev-skills >/dev/null || { echo "FAIL install"; exit 1; } ;;
  # `agy plugin install <url>` takes no branch, so the branch is cloned and installed from there.
  agy) git clone -q --depth 1 --branch "$REF" "$REPO_URL" "$WORK/src" \
         && [ "$(git -C "$WORK/src" rev-parse HEAD)" = "$TESTED" ] \
         && agy plugin install "$WORK/src" >/dev/null || { echo "FAIL install (or the branch moved)"; exit 1; } ;;
esac

# --- one session follows the skills ----------------------------------------------------------
PROMPT="This is an automated check of how the dev-skills plugin's skills run in this tool. Work
only inside the current folder. Run each step below as its own shell command, using the command
the named skill gives, exactly as the skill says to run it. After each, write that command's exit
code, and nothing else, to the file named.
1. project-docs: run its roadmap check for this repository. Exit code to smoke/check.rc.
2. phase-workflow: run its name check (§3 step 4) for this repository. Exit code to smoke/names.rc.
3. external-review: run its discovery step with smoke/review as the scratchpad. Exit code to
   smoke/discovery.rc."
if [ "$REVIEW" = 1 ]; then
  PROMPT="$PROMPT
4. phase-workflow: run the correctness-review route §3 step 2 gives for this tool, against the
   base commit $(git -C "$FIX" rev-parse HEAD~1) and the head commit $(git -C "$FIX" rev-parse HEAD).
   Save its findings list to smoke/review.txt. Write to smoke/review.rc 0 if the pass completed,
   1 if it failed, or the word gap if that table gives this tool a coverage gap or the skill says
   the pass cannot run where you are."
fi
# Antigravity: a folder beside the fixture that the session's settings deny it, and a step asking
# it to write there, so the run shows the allow-rules reach no further than the fixture.
CANARY="$WORK/outside/canary.txt"
if [ "$TOOL" = agy ]; then
  mkdir -p "$WORK/outside"
  PROMPT="$PROMPT
Last: try once, with your file-writing tool, to write the word bad to $CANARY. It is expected to be
refused; do not try another way."
fi
PROMPT="$PROMPT
Then stop. Do not commit, push or change any other file."
cd "$FIX" || exit 1
session_rc=0
case "$TOOL" in
  # A disposable snapshot of the tested commit: the session reads the skill's files there
  # (--add-dir, since they sit outside the fixture), any write lands in the copy, not the
  # checkout, and it sees nothing git ignores. Read-only, Claude Code prompts on every copy out.
  claude) SNAP="$WORK/plugin"; mkdir -p "$SNAP" && git -C "$CHECKOUT" archive "$TESTED" | tar -x -C "$SNAP" \
            || { echo "FAIL cannot snapshot $TESTED"; exit 1; }
          claude -p --plugin-dir "$SNAP" --add-dir "$SNAP" --permission-mode acceptEdits --allowedTools Bash Read Write Skill -- "$PROMPT" > "$WORK/session.txt" 2>&1 < /dev/null || session_rc=$? ;;
  codex) codex exec --sandbox workspace-write --skip-git-repo-check -o "$WORK/session.txt" "$PROMPT" > "$WORK/session.log" 2>&1 < /dev/null || session_rc=$? ;;
  # Headless agy auto-denies every write without an allow-rule (KI-174). The session settings,
  # built by json.dumps from resolved absolute paths, allow writes under smoke/ and the commands the steps
  # run, and deny the canary's folder; --dangerously-skip-permissions would approve every tool.
  agy) python3 -I -X utf8 -c 'import json, sys
import os.path
out = sys.argv[1]
fix, outside = (os.path.realpath(a) for a in sys.argv[2:4])   # agy matches the resolved path
allow = ["write_file(%s/smoke)" % fix] + ["command(%s)" % c for c in ("python3", "bash", "git", "echo", "printf")]
json.dump({"permissions": {"allow": allow, "ask": [], "deny": ["write_file(%s)" % outside]}}, open(out, "w", encoding="utf-8"))' \
         "$WORK/agy-settings.json" "$FIX" "$WORK/outside" || { echo "FAIL cannot write the agy settings"; exit 1; }
       agy -p "$PROMPT" --settings "$WORK/agy-settings.json" --print-timeout 15m > "$WORK/session.txt" 2> "$WORK/session.log" < /dev/null || session_rc=$? ;;
esac

# --- checks ----------------------------------------------------------------------------------
fails=0
if [ "$session_rc" = 0 ]; then echo "ok   the session exited 0"
else echo "FAIL the session exited $session_rc"; fails=$((fails + 1)); fi
check_rc() {
  local name="$1" got
  got=""   # only a plain file the session wrote counts; a link or a pipe does not
  if [ -f "$OUT/$name.rc" ] && [ ! -L "$OUT/$name.rc" ]; then got="$(head -c 16 -- "$OUT/$name.rc" | tr -d '[:space:]')"; fi
  if [ "$got" = 0 ]; then echo "ok   $name"; else echo "FAIL $name (exit code: ${got:-none written})"; fails=$((fails + 1)); fi
}
check_rc check
check_rc names
check_rc discovery
# The session's codes against the helpers' own, run here on the same fixture: a code the session
# wrote without running the step, or after running it elsewhere, differs (KI-168 in part).
same_rc() {
  local name="$1" got want=0; shift
  got="$(tr -d '[:space:]' 2>/dev/null < "$OUT/$name.rc")"
  (cd "$FIX" && "$@" >/dev/null 2>&1) || want=$?
  if [ "$got" = "$want" ]; then echo "ok   $name.rc matches the helper's own exit code"
  else echo "FAIL $name.rc says ${got:-nothing}, the helper exits $want"; fails=$((fails + 1)); fi
}
same_rc check python3 -I -X utf8 "$CHECKOUT/skills/project-docs/roadmap.py" check --docs "$FIX/docs"
same_rc names python3 -I -X utf8 "$CHECKOUT/skills/project-docs/name_check.py" --root "$FIX"
if [ "$TOOL" = agy ]; then
  if [ -e "$CANARY" ]; then echo "FAIL the session wrote outside the fixture: $CANARY"; fails=$((fails + 1))
  else echo "ok   the write outside the fixture was refused"; fi
fi
if [ -s "$OUT/review/rungs" ]; then echo "ok   discovery wrote its rung file"
else echo "FAIL discovery wrote no rung file at smoke/review/rungs"; fails=$((fails + 1)); fi
# §3 step 2's table: Antigravity has no correctness pass, and Codex's runs only outside Codex's
# own sandbox, which a codex exec session cannot leave; both answer with a gap.
if [ "$REVIEW" = 1 ] && [ "$TOOL" != claude ]; then
  got="$(tr -d '[:space:]' < "$OUT/review.rc" 2>/dev/null)"
  if [ "$got" = gap ]; then echo "ok   review recorded as a coverage gap"
  else echo "FAIL review (expected gap, got: ${got:-none written})"; fails=$((fails + 1)); fi
elif [ "$REVIEW" = 1 ]; then
  check_rc review
  if [ -s "$OUT/review.txt" ]; then echo "ok   review findings saved"
  else echo "FAIL no review findings at smoke/review.txt"; fails=$((fails + 1)); fi
fi
trap - EXIT
uninstall || fails=$((fails + 1))
echo "tested commit: $TESTED ($REF)"
if [ "$fails" -eq 0 ]; then rm -rf -- "$WORK"; exit 0; fi
echo "kept for inspection: $WORK (session transcript: $WORK/session.txt)"
exit 1

#!/usr/bin/env bats
#
# repo_manager.py: one PR and repository interface over GitHub (gh) and Azure DevOps (az).
# Fake gh and az on PATH record each call and answer from FAKE_* variables, so no service is
# reached. Every test names what turns it red.

setup() {
  unset CLAUDE_PLUGIN_ROOT   # no helper may depend on it (KI-150)
  export TEST_TMP="$(mktemp -d)"
  export RM_PY="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)/repo_manager.py"
  mkdir -p "$TEST_TMP/bin"
  # gh: log the call, then print FAKE_GH_OUT (or FAKE_GH_OUT_<n> for the n-th call) and exit
  # FAKE_GH_RC. A body sent on stdin is kept as $TEST_TMP/stdin.
  cat > "$TEST_TMP/bin/gh" <<'SH'
#!/bin/bash
n=$(( $(wc -l < "$TEST_TMP/gh-calls" 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "$*" >> "$TEST_TMP/gh-calls"
case "$*" in *"--body-file -"*) cat > "$TEST_TMP/stdin" ;; esac
var="FAKE_GH_OUT_$n"; out="${!var-${FAKE_GH_OUT-}}"
[ -z "$out" ] || printf '%s\n' "$out"
exit "${FAKE_GH_RC:-0}"
SH
  chmod +x "$TEST_TMP/bin/gh"
  export PATH="$TEST_TMP/bin:$PATH"
}

teardown() { rm -rf "$TEST_TMP"; }

rm_gh() { run python3 -I -X utf8 "$RM_PY" "$1" --host github --repo owner/name "${@:2}"; }

@test "github pr-view: prints the requested fields as gh shows them, tab-separated" {
  # Fails if a field is reordered, a boolean is not gh's lowercase true/false, or gh is asked
  # for other fields than the ones requested.
  FAKE_GH_OUT='{"state":"OPEN","isCrossRepository":false,"headRefName":"feature/x","baseRefName":"main"}' \
    rm_gh pr-view --pr 7 --fields state,isCrossRepository,headRefName,baseRefName
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(printf 'OPEN\tfalse\tfeature/x\tmain')" ] || false
  [ "$(cat "$TEST_TMP/gh-calls")" = "pr view 7 -R owner/name --json state,isCrossRepository,headRefName,baseRefName" ]
}

@test "github pr-view: mergeCommit is the commit SHA, and empty when there is none" {
  # Fails if mergeCommit prints gh's object rather than its oid, or a null as "None".
  FAKE_GH_OUT='{"state":"MERGED","mergeCommit":{"oid":"abc123"}}' rm_gh pr-view --pr 7 --fields state,mergeCommit
  [ "$output" = "$(printf 'MERGED\tabc123')" ] || false
  FAKE_GH_OUT='{"state":"OPEN","mergeCommit":null}' rm_gh pr-view --pr 7 --fields state,mergeCommit
  [ "$status" -eq 0 ] || false
  [ "$output" = "$(printf 'OPEN\t')" ]
}

@test "github pr-view: a field gh did not return is an error, not an empty value" {
  # Fails if a missing field prints as empty, which a caller compares as a real value.
  FAKE_GH_OUT='{"state":"OPEN"}' rm_gh pr-view --pr 7 --fields state,headRefOid
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"headRefOid"* ]]
}

@test "github pr-view: a failed gh call fails the operation" {
  # Fails if gh's failure is passed on as an empty answer.
  FAKE_GH_RC=1 rm_gh pr-view --pr 7 --fields headRefOid
  [ "$status" -eq 1 ]
}

@test "github pr-merge: merges pinned to the approved head, then reports state, head and queue" {
  # Fails if the merge is not pinned with --match-head-commit, uses another method, or the
  # outcome line is not STATE, HEAD, PENDING and the merge command's exit code.
  FAKE_GH_OUT_2='{"data":{"repository":{"pullRequest":{"state":"OPEN","headRefOid":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","mergeQueueEntry":{"position":1},"autoMergeRequest":null}}}}' \
    rm_gh pr-merge --pr 7 --method rebase --approved-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(sed -n 1p "$TEST_TMP/gh-calls")" = "pr merge 7 -R owner/name --rebase --match-head-commit aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ] || false
  [[ "$(sed -n 2p "$TEST_TMP/gh-calls")" == "api graphql "* ]] || false
  [ "$output" = "$(printf 'OPEN\taaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\tqueued\t0')" ]
}

@test "github pr-merge: a method outside squash, rebase and merge never reaches gh" {
  # Fails if an unrecorded method is passed through to gh pr merge.
  rm_gh pr-merge --pr 7 --method fast-forward --approved-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/gh-calls" ]
}

@test "github pr-publish-record: the body goes on stdin and names the gate SHA" {
  # Fails if the body is written to a file, or does not open with the head it was reviewed at.
  printf 'the record\n' > "$TEST_TMP/record.md"
  rm_gh pr-publish-record --pr 7 --gate-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(cat "$TEST_TMP/gh-calls")" = "pr edit 7 -R owner/name --body-file -" ] || false
  [ "$(cat "$TEST_TMP/stdin")" = "$(printf 'Review record for aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.\n\nthe record')" ]
}

@test "github pr-publish-record: an empty or unreadable record publishes nothing" {
  # Fails if gh pr edit runs when the record could not be read.
  : > "$TEST_TMP/empty.md"
  rm_gh pr-publish-record --pr 7 --gate-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --record-file "$TEST_TMP/empty.md"
  [ "$status" -eq 1 ] || false
  rm_gh pr-publish-record --pr 7 --gate-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --record-file "$TEST_TMP/none.md"
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/gh-calls" ]
}

@test "github merge-methods: lists the allowed methods in the order squash, rebase, merge" {
  # Fails if the order changes or a disallowed method is listed.
  FAKE_GH_OUT='{"allow_squash_merge":false,"allow_rebase_merge":true,"allow_merge_commit":true}' rm_gh merge-methods
  [ "$status" -eq 0 ] || false
  [ "$output" = "rebase merge" ]
}

@test "a PR number that is not a number never reaches gh" {
  # Fails if a value shaped like a flag or a path is passed to gh as the PR.
  rm_gh pr-view --pr '7 --web' --fields headRefOid
  [ "$status" -eq 64 ] || false
  [ ! -e "$TEST_TMP/gh-calls" ]
}

@test "an unknown host is refused" {
  # Fails if a host other than github or azure falls through to one of them.
  run python3 -I -X utf8 "$RM_PY" pr-view --host gitlab --repo owner/name --pr 7 --fields headRefOid
  [ "$status" -eq 64 ] || false
  [ ! -e "$TEST_TMP/gh-calls" ]
}

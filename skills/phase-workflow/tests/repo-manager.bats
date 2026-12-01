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
  chmod +x "$TEST_TMP/bin/gh"; win_shim "$TEST_TMP/bin/gh"
  export PATH="$TEST_TMP/bin:$PATH"
}

teardown() { rm -rf "$TEST_TMP"; }

# On Windows (Git Bash) some fixtures cannot be built: ln -s copies, chmod and POSIX signals
# do nothing, and a PATH of /tmp folders or symlinked tools does not reach native programs.
skip_on_windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) skip "Windows: $1" ;; esac; }

# win_shim <fake>: on Windows, a .cmd beside a bash fake, so a native program can start it.
win_shim() {
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) return 0 ;; esac
  printf '@"%s" "%%~dp0%s" %%*\r\n' "$(cygpath -w "$(command -v bash)")" "$(basename "$1")" > "$1.cmd"
}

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
  skip_on_windows "the fake gh is a .cmd, and the GraphQL query cannot pass cmd.exe; the real gh is an .exe"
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

# --- Azure DevOps: the read side ---------------------------------------------------------------

GUID=11111111-2222-3333-4444-555555555555
PROJECT_ID=99999999-8888-7777-6666-555555555555

# azure_fixture: a git repository whose origin is an Azure DevOps URL (a bare repo stands in
# for the server), with feature/x pushed, and a fake az answering the shapes the handoff
# recorded, with invented names.
azure_fixture() {
  export WORK="$TEST_TMP/work" BARE="$TEST_TMP/origin.git"
  git init -q --bare "$BARE"
  git init -q -b main "$WORK"
  git -C "$WORK" config user.email t@example.invalid
  git -C "$WORK" config user.name Test
  git -C "$WORK" commit -q --allow-empty -m base
  git -C "$WORK" switch -q -c feature/x
  git -C "$WORK" commit -q --allow-empty -m work
  export TIP="$(git -C "$WORK" rev-parse HEAD)"
  git -C "$WORK" push -q "$BARE" main feature/x
  git -C "$WORK" remote add origin "https://dev.azure.com/contoso/Example%20Project/_git/web%20app"
  # git reads the bare repo whenever it is asked for that URL, so ls-remote works offline.
  local native="$BARE"; command -v cygpath >/dev/null && native="$(cygpath -m "$BARE")"   # git.exe reads no /tmp path
  git -C "$WORK" config "url.$native.insteadOf" "https://dev.azure.com/contoso/Example%20Project/_git/web%20app"
  export FAKE_AZ_PROJECTS='{"value":[{"id":"'$PROJECT_ID'","name":"Example Project"},{"id":"00000000-0000-0000-0000-000000000000","name":"Other"}]}'
  export FAKE_AZ_REPOS='[{"id":"'$GUID'","name":"web app","defaultBranch":"refs/heads/main","project":{"id":"'$PROJECT_ID'","name":"Example Project"}}]'
  export FAKE_AZ_POLICIES='[]'
  export FAKE_AZ_PR='{"pullRequestId":7,"status":"active","isDraft":true,"sourceRefName":"refs/heads/feature/x","targetRefName":"refs/heads/main","forkSource":null,"lastMergeSourceCommit":{"commitId":"'$TIP'"},"lastMergeCommit":{"commitId":"abcdefabcdefabcdefabcdefabcdefabcdefabcd"},"repository":{"id":"'$GUID'","project":{"id":"'$PROJECT_ID'"}}}'
  cat > "$TEST_TMP/bin/az" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$TEST_TMP/az-calls"
case "$*" in
  *"devops project list"*) printf '%s\n' "$FAKE_AZ_PROJECTS" ;;
  *"repos policy list"*) printf '%s\n' "$FAKE_AZ_POLICIES" ;;
  *"repos list"*) printf '%s\n' "$FAKE_AZ_REPOS" ;;
  *"repos pr show"*) printf '%s\n' "$FAKE_AZ_PR" ;;
  *) echo "fake az: unexpected call" >&2; exit 2 ;;
esac
SH
  chmod +x "$TEST_TMP/bin/az"; win_shim "$TEST_TMP/bin/az"
  cd "$WORK"
}

rm_az() { run python3 -I -X utf8 "$RM_PY" "$1" --host azure --repo "contoso/Example Project/web app" "${@:2}"; }

@test "azure repo-identity: each clone URL form gives org/project/repo, decoded" {
  # Fails if a documented Azure DevOps clone form is not recognised, %20 is not decoded, or a
  # credential in the URL reaches the output.
  azure_fixture
  for url in "https://dev.azure.com/contoso/Example%20Project/_git/web%20app" \
             "https://contoso@dev.azure.com/contoso/Example%20Project/_git/web%20app" \
             "https://user:s3cret@dev.azure.com/contoso/Example%20Project/_git/web%20app" \
             "https://contoso.visualstudio.com/Example%20Project/_git/web%20app" \
             "https://contoso.visualstudio.com/DefaultCollection/Example%20Project/_git/web%20app" \
             "git@ssh.dev.azure.com:v3/contoso/Example%20Project/web%20app" \
             "ssh://git@ssh.dev.azure.com/v3/contoso/Example%20Project/web%20app"; do
    git remote set-url origin "$url"
    rm_az repo-identity
    [ "$status" -eq 0 ] || { echo "$url: $output"; false; }
    [ "$output" = "contoso/Example Project/web app" ] || { echo "$url: $output"; false; }
  done
  [[ "$output" != *s3cret* ]]
}

@test "azure repo-identity: a host that only looks like Azure DevOps is refused" {
  # Fails if the host is matched as a substring, so a lookalike URL is taken for Azure DevOps.
  azure_fixture
  for url in "https://evil.example/dev.azure.com/contoso/p/_git/r" "https://dev.azure.com.evil.example/contoso/p/_git/r"; do
    git remote set-url origin "$url"
    rm_az repo-identity
    [ "$status" -eq 1 ] || { echo "$url: $output"; false; }
  done
}

@test "azure repo-id: the GUID is found without a project or repository name on az's command line" {
  # Fails if a name (which can hold spaces, and reaches cmd.exe on Windows) is passed to az,
  # or the wrong repository's GUID is printed.
  azure_fixture
  rm_az repo-id
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$GUID" ] || false
  ! grep -q 'Example' "$TEST_TMP/az-calls" || false
  ! grep -q 'web app' "$TEST_TMP/az-calls" || false
  grep -q -- "--detect false" "$TEST_TMP/az-calls"
}

@test "azure default-branch: the branch name without refs/heads/" {
  # Fails if the full ref is printed, which the gate compares against a bare branch name.
  azure_fixture
  rm_az default-branch --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = main ]
}

@test "azure merge-methods: no strategy policy allows squash and merge, never rebase" {
  # Fails if Azure DevOps rebase, which rewrites the source branch, is offered.
  azure_fixture
  rm_az merge-methods --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "squash merge" ] || false
  grep -q -- "--repository-id $GUID" "$TEST_TMP/az-calls"
}

@test "azure merge-methods: only enabled, blocking strategy policies count, intersected" {
  # Fails if a disabled or optional policy changes the methods, or two blocking policies are
  # not intersected.
  azure_fixture
  strategy='{"displayName":"Require a merge strategy"}'
  FAKE_AZ_POLICIES='[
    {"isEnabled":true,"isBlocking":true,"type":'"$strategy"',"settings":{"allowSquash":true,"allowNoFastForward":true}},
    {"isEnabled":true,"isBlocking":true,"type":'"$strategy"',"settings":{"allowSquash":false,"allowNoFastForward":true,"allowRebase":true}},
    {"isEnabled":false,"isBlocking":true,"type":'"$strategy"',"settings":{"allowNoFastForward":false}},
    {"isEnabled":true,"isBlocking":false,"type":'"$strategy"',"settings":{"allowNoFastForward":false}},
    {"isEnabled":true,"isBlocking":true,"type":{"displayName":"Build"},"settings":{}}]' \
    rm_az merge-methods --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "merge" ]
}

@test "azure merge-methods: a branch that allows only rebase is refused" {
  # Fails if a rebase-only branch yields an empty list that a caller reads as no methods at all
  # rather than a stop with a reason.
  azure_fixture
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"displayName":"Require a merge strategy"},"settings":{"allowRebase":true}}]' \
    rm_az merge-methods --repo-id "$GUID"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *rebase* ]]
}

@test "azure pr-view: maps the PR to gh's field names and values" {
  # Fails if a status, ref, draft flag, fork or head is not given as gh would show it.
  azure_fixture
  rm_az pr-view --repo-id "$GUID" --pr 7 --fields state,isCrossRepository,headRefName,baseRefName,isDraft,headRefOid
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(printf 'OPEN\tfalse\tfeature/x\tmain\ttrue\t%s' "$TIP")" ] || false
  FAKE_AZ_PR="${FAKE_AZ_PR/\"active\"/\"completed\"}" rm_az pr-view --repo-id "$GUID" --pr 7 --fields state,mergeCommit
  [ "$output" = "$(printf 'MERGED\tabcdefabcdefabcdefabcdefabcdefabcdefabcd')" ] || false
  FAKE_AZ_PR="${FAKE_AZ_PR/\"active\"/\"abandoned\"}" rm_az pr-view --repo-id "$GUID" --pr 7 --fields state,mergeCommit
  [ "$output" = "$(printf 'CLOSED\t')" ]
}

@test "azure pr-view: a PR in another repository is refused" {
  # Fails if a PR number from another repository in the organisation is read as this phase's.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"repository\":{\"id\":\"$GUID\"/\"repository\":{\"id\":\"00000000-0000-0000-0000-000000000000\"}" \
    rm_az pr-view --repo-id "$GUID" --pr 7 --fields state
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "azure pr-view: a PR head that disagrees with the branch tip is refused" {
  # Fails if lastMergeSourceCommit, which can lag a push, is reported as the head when the
  # source branch has moved on.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/$TIP/0000000000000000000000000000000000000000}" \
    rm_az pr-view --repo-id "$GUID" --pr 7 --fields headRefOid --settle-seconds 0
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "azure: an operation on the repository without --repo-id is a usage error" {
  # Fails if Azure DevOps calls fall back to the repository name, which a policy query reads
  # as no repository and answers with no policies.
  azure_fixture
  rm_az merge-methods
  [ "$status" -eq 64 ] || false
  [ ! -e "$TEST_TMP/az-calls" ]
}

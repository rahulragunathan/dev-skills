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
  # Fails if gh's exit code is ignored: here gh prints a well-formed answer and still fails.
  FAKE_GH_RC=1 FAKE_GH_OUT='{"headRefOid":"abc"}' rm_gh pr-view --pr 7 --fields headRefOid
  [ "$status" -eq 1 ] || false
  [[ "$output" != *abc* ]]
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
  *"repos pr show"*)
    # Once a completion PATCH has landed, the PR reads as completed.
    if [ -e "$TEST_TMP/completed" ]; then printf '%s\n' "${FAKE_AZ_PR/\"active\"/\"completed\"}"
    else printf '%s\n' "$FAKE_AZ_PR"; fi ;;
  *"repos pr policy list"*) printf '%s\n' "${FAKE_AZ_EVALUATIONS:-[]}" ;;
  *"repos pr update"*) ;;
  *"devops invoke"*)
    # Keep the request body (the file named by --in-file, in the current folder) and answer
    # with FAKE_AZ_<RESOURCE>_<METHOD>.
    n=$(ls "$TEST_TMP"/in-*.json 2>/dev/null | wc -l | tr -d ' ')
    args=("$@"); resource="" method="" file=""
    for i in "${!args[@]}"; do
      case "${args[$i]}" in
        --resource) resource="${args[$((i+1))]}" ;;
        --http-method) method="${args[$((i+1))]}" ;;
        --in-file) file="${args[$((i+1))]}" ;;
      esac
    done
    [ -z "$file" ] || cp "$file" "$TEST_TMP/in-$((n+1))-$resource-$method.json"
    [ "$resource:$method" != "pullRequests:PATCH" ] || ! grep -q '"completed"' "$file" || touch "$TEST_TMP/completed"
    var="FAKE_AZ_${resource}_${method}"; out="${!var-}"; [ -n "$out" ] || out='{}'
    printf '%s\n' "$out" ;;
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

# --- Azure DevOps: the write side --------------------------------------------------------------

SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

@test "azure pr-create: a draft PR whose title and body never reach the command line" {
  # Fails if the title or body is passed as an argument (on Windows, cmd.exe would read & and
  # %VAR% in them), the PR is not a draft, or the refs are not full refs.
  azure_fixture
  printf 'Fix & ship %%PATH%% "now"\n' > "$TEST_TMP/title"; printf 'Body text.\n' > "$TEST_TMP/body"
  FAKE_AZ_pullRequests_POST='{"pullRequestId":12}' \
    rm_az pr-create --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 12 ] || false
  ! grep -q 'ship' "$TEST_TMP/az-calls" || false
  body="$(cat "$TEST_TMP"/in-*-pullRequests-POST.json)"
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["isDraft"] is True and d["sourceRefName"]=="refs/heads/feature/x" and d["targetRefName"]=="refs/heads/main" and d["title"]=="Fix & ship %PATH% \"now\"", d' "$body"
}

@test "azure pr-create: a description over 4,000 characters is refused before any call" {
  # Fails if a body Azure DevOps would cut or refuse is sent.
  azure_fixture
  printf 'T\n' > "$TEST_TMP/title"; head -c 4001 /dev/zero | tr '\0' x > "$TEST_TMP/body"
  rm_az pr-create --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 1 ] || false
  [ ! -e "$TEST_TMP/az-calls" ]
}

@test "azure pr-ready: marks the PR ready with az repos pr update" {
  # Fails if the draft flag is not cleared on this PR.
  azure_fixture
  rm_az pr-ready --repo-id "$GUID" --pr 7
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -q -- "repos pr update --id 7 --draft false" "$TEST_TMP/az-calls"
}

evaluation() { printf '{"status":"%s","configuration":{"isEnabled":%s,"isBlocking":%s,"type":{"displayName":"%s"}}}' "$@"; }

@test "azure pr-checks: approved and not-applicable pass; optional and disabled policies are ignored" {
  # Fails if a policy that cannot block the merge holds it, or a passing set is not exit 0.
  azure_fixture
  FAKE_AZ_EVALUATIONS="[$(evaluation approved true true Build),$(evaluation notApplicable true true Comments),$(evaluation rejected true false Optional),$(evaluation rejected false true Off)]" \
    rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
}

@test "azure pr-checks: a pending blocking policy waits, and a rejected or unknown one stops" {
  # Fails if a queued reviewer policy, a rejected build or an unknown status passes.
  azure_fixture
  FAKE_AZ_EVALUATIONS="[$(evaluation queued true true 'Minimum number of reviewers')]" \
    rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"WAITING ON Minimum number of reviewers"* ]] || false
  FAKE_AZ_EVALUATIONS="[$(evaluation rejected true true Build)]" rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"REJECTED Build"* ]] || false
  FAKE_AZ_EVALUATIONS="[$(evaluation strange true true Build)]" rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 1 ]
}

@test "azure pr-merge: completes pinned to the approved head, then reads the merge back" {
  # Fails if completion is sent without lastMergeSourceCommit, with another strategy, with
  # policy bypass, or deleting the source branch; or the outcome is not read back.
  azure_fixture
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method merge --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(printf 'MERGED\t%s\tnone\t0' "$TIP")" ] || false
  body="$(cat "$TEST_TMP"/in-*-pullRequests-PATCH.json)"
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); o=d["completionOptions"]; assert d["status"]=="completed" and d["lastMergeSourceCommit"]["commitId"]==sys.argv[2] and o["mergeStrategy"]=="noFastForward" and o["bypassPolicy"] is False and o["deleteSourceBranch"] is False, d' "$body" "$TIP"
}

@test "azure pr-merge: a pending reviewer policy stops the merge before completion is sent" {
  # Fails if completion is attempted while a blocking policy is pending.
  azure_fixture
  FAKE_AZ_EVALUATIONS="[$(evaluation queued true true 'Minimum number of reviewers')]" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"$(printf 'OPEN\t%s\tpolicy\t1' "$TIP")"* ]] || false
  [[ "$output" == *"WAITING ON Minimum number of reviewers"* ]] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null
}

@test "azure pr-merge: a completed PR is not completed again, and a retargeted one is refused" {
  # Fails if a rerun after a lost response sends a second completion, or a PR whose target
  # branch changed is completed into it.
  azure_fixture
  touch "$TEST_TMP/completed"
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == MERGED* ]] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null || false
  rm "$TEST_TMP/completed"
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base release --settle-seconds 0
  [ "$status" -eq 1 ] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null
}

@test "azure pr-merge: Azure DevOps rebase is refused" {
  # Fails if a rebase completion, which rewrites the source branch, is sent.
  azure_fixture
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method rebase --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 1 ] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null
}

@test "azure pr-publish-record: a closed thread naming the gate SHA, updated on a rerun" {
  # Fails if the record thread is created active (a comment-resolution policy would then block
  # the merge), lacks the gate SHA, or a rerun posts a second thread.
  azure_fixture
  printf 'the record\n' > "$TEST_TMP/record.md"
  FAKE_AZ_pullRequestThreads_GET='{"value":[]}' \
    rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$SHA" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  post="$(cat "$TEST_TMP"/in-*-pullRequestThreads-POST.json)"
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); c=d["comments"][0]["content"]; assert d["status"]=="closed" and sys.argv[2] in c and "the record" in c, d' "$post" "$SHA"
  existing='{"value":[{"id":31,"comments":[{"id":1,"content":"<!-- phase-workflow review record -->\nold"}]}]}'
  FAKE_AZ_pullRequestThreads_GET="$existing" \
    rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$SHA" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(ls "$TEST_TMP"/in-*-pullRequestThreads-POST.json | wc -l | tr -d ' ')" = 1 ] || false
  ls "$TEST_TMP"/in-*-pullRequestThreadComments-PATCH.json
}

# --- host detection and the phase-start discovery ----------------------------------------------

@test "host: origin's hostname picks GitHub or Azure DevOps exactly, and anything else is refused" {
  # Fails if the host is matched as a substring, or an unknown host falls through to one of them.
  azure_fixture
  for pair in "git@github.com:owner/name.git github" "https://github.com/owner/name azure-not" \
              "https://dev.azure.com/contoso/p/_git/r azure" "git@ssh.dev.azure.com:v3/contoso/p/r azure"; do
    set -- $pair
    git remote set-url origin "$1"
    run python3 -I -X utf8 "$RM_PY" host
    case "$2" in
      azure-not) [ "$output" = github ] || { echo "$1: $output"; false; } ;;
      *) [ "$output" = "$2" ] || { echo "$1: $output"; false; } ;;
    esac
  done
  for url in "https://gitlab.com/owner/name" "https://github.com.evil.example/owner/name"; do
    git remote set-url origin "$url"
    run python3 -I -X utf8 "$RM_PY" host
    [ "$status" -eq 1 ] || { echo "$url: $output"; false; }
  done
}

@test "discover-repo.sh: on Azure DevOps it records the host, the GUID and the first allowed method" {
  # Fails if the phase-start discovery omits HOST or REPO_ID, or picks a method the policies
  # do not allow.
  azure_fixture
  git remote set-url origin "https://dev.azure.com/contoso/Example%20Project/_git/web%20app"
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"displayName":"Require a merge strategy"},"settings":{"allowNoFastForward":true}}]' \
    run bash "$(dirname "$RM_PY")/discover-repo.sh"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *$'\nHOST=azure\n'* ]] || { echo "$output"; false; }
  [[ "$output" == *$'\nREPO=contoso/Example Project/web app\n'* ]] || false
  [[ "$output" == *$'\nREPO_ID='"$GUID"$'\n'* ]] || false
  [[ "$output" == *$'\nDEFAULT_BRANCH=main\n'* ]] || false
  [[ "$output" == *$'\nMERGE_METHOD=merge'* ]]
}

@test "discover-repo.sh: on GitHub it records an empty REPO_ID and gh's first allowed method" {
  # Fails if the GitHub discovery changes: the repository from origin, its default branch, and
  # squash, rebase, merge in that order.
  azure_fixture
  git remote set-url origin "git@github.com:owner/name.git"
  local native="$BARE"; command -v cygpath >/dev/null && native="$(cygpath -m "$BARE")"
  git config "url.$native.insteadOf" "git@github.com:owner/name.git"
  FAKE_GH_OUT_1='{"nameWithOwner":"owner/name"}' FAKE_GH_OUT_2='{"defaultBranchRef":{"name":"main"}}' \
  FAKE_GH_OUT_3='{"allow_squash_merge":false,"allow_rebase_merge":true,"allow_merge_commit":true}' \
    run bash "$(dirname "$RM_PY")/discover-repo.sh"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *$'\nHOST=github\nREPO=owner/name\nREPO_ID=\nDEFAULT_BRANCH=main\nMERGE_METHOD=rebase'* ]]
}

# --- from /code-review high ---------------------------------------------------------------------

@test "an empty --host and --repo-id, as a GitHub phase records them, mean GitHub" {
  # Fails if the documented call with the recorded values (REPO_ID empty, HOST absent in an
  # older record) stops at a usage error on GitHub.
  FAKE_GH_OUT='{"headRefOid":"abc"}' run python3 -I -X utf8 "$RM_PY" pr-view --host "" --repo owner/name --repo-id "" --pr 7 --fields headRefOid
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = abc ]
}

@test "azure pr-view: a closed PR's head is read without its deleted branch" {
  # Fails if the head of a completed PR must still match a branch tip, which branch cleanup
  # has removed, so a rerun of the release tag or the cleanup stops.
  azure_fixture
  git -C "$WORK" push -q "$BARE" ":feature/x"
  FAKE_AZ_PR="${FAKE_AZ_PR/\"active\"/\"completed\"}" \
    rm_az pr-view --repo-id "$GUID" --pr 7 --fields state,headRefOid --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(printf 'MERGED\t%s' "$TIP")" ]
}

@test "azure pr-merge: a completion that failed (conflicts) is a stop, not a merge in flight" {
  # Fails if a PR left active with completionQueueTime after its merge failed is reported as
  # completing forever, so a rerun never completes it again.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false,\"completionQueueTime\":\"2026-12-01T00:00:00Z\",\"mergeStatus\":\"conflicts\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"$(printf 'OPEN\t%s\tnone\t1' "$TIP")"* ]] || false
  [[ "$output" == *conflicts* ]] || false
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false,\"completionQueueTime\":\"2026-12-01T00:00:00Z\",\"mergeStatus\":\"queued\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [[ "$output" == *"$(printf 'OPEN\t%s\tcompleting\t0' "$TIP")"* ]]
}

@test "azure repo-identity: the legacy vs-ssh.visualstudio.com form is recognised" {
  # Fails if a clone made with the older SSH host is refused at phase start.
  azure_fixture
  git remote set-url origin "contoso@vs-ssh.visualstudio.com:v3/contoso/Example%20Project/web%20app"
  rm_az repo-identity
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "contoso/Example Project/web app" ]
}

@test "a record file that is not UTF-8 is refused with a reason, not a traceback" {
  # Fails if a cp1252 record escapes as a Python traceback instead of one reason line.
  printf 'caf\xe9\n' > "$TEST_TMP/record.md"
  rm_gh pr-publish-record --pr 7 --gate-sha aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 1 ] || false
  [[ "$output" != *Traceback* ]] || false
  [ ! -e "$TEST_TMP/gh-calls" ]
}

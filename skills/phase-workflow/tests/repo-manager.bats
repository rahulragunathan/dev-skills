#!/usr/bin/env bats
bats_require_minimum_version 1.5.0   # run --separate-stderr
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
  FAKE_GH_RC=1 FAKE_GH_OUT='{"headRefOid":"abc"}' \
    run --separate-stderr python3 -I -X utf8 "$RM_PY" pr-view --host github --repo owner/name --pr 7 --fields headRefOid
  [ "$status" -eq 1 ] || false
  [ -z "$output" ] || false
  [[ "$stderr" == *failed* ]]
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
printf '%s\n' "${AZURE_CORE_COLLECT_TELEMETRY-unset}" >> "$TEST_TMP/az-telemetry"
printf '%s\n' "$PWD" >> "$TEST_TMP/az-cwd"
for a in "$@"; do
  [[ "$a" =~ ^[A-Za-z0-9._:/=@+~,-]+$ ]] || { echo "fake az: not a plain token: $a" >&2; exit 3; }
done
case "$*" in
  *"devops project list"*)
    if [[ "$*" == *"--skip 100"* ]]; then printf '%s\n' "${FAKE_AZ_PROJECTS_PAGE2:-{\"value\":[]\}}"
    else printf '%s\n' "$FAKE_AZ_PROJECTS"; fi ;;
  *"repos policy list"*) printf '%s\n' "$FAKE_AZ_POLICIES" ;;
  *"repos list"*) printf '%s\n' "$FAKE_AZ_REPOS" ;;
  *"repos pr show"*)
    # Once a completion PATCH has landed, the PR reads as completed.
    stale=0; [ -e "$TEST_TMP/stale" ] && stale=$(cat "$TEST_TMP/stale")
    if [ -e "$TEST_TMP/completed" ] && [ "$stale" -lt "${FAKE_AZ_STALE_READS:-0}" ]; then
      echo $((stale + 1)) > "$TEST_TMP/stale"; printf '%s\n' "$FAKE_AZ_PR"
    elif [ -e "$TEST_TMP/completed" ] && [ -n "${FAKE_AZ_PR_AFTER:-}" ]; then printf '%s\n' "$FAKE_AZ_PR_AFTER"
    elif [ -e "$TEST_TMP/completed" ]; then printf '%s\n' "${FAKE_AZ_PR/\"active\"/\"completed\"}"
    else printf '%s\n' "$FAKE_AZ_PR"; fi ;;
  *"repos pr policy list"*)
    if [ -e "$TEST_TMP/evaluated" ] && [ -n "${FAKE_AZ_EVALUATIONS_LATER:-}" ]; then printf '%s\n' "$FAKE_AZ_EVALUATIONS_LATER"
    else touch "$TEST_TMP/evaluated"; printf '%s\n' "${FAKE_AZ_EVALUATIONS-[]}"; fi ;;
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
    # As az's telemetry upload does: a detached child that keeps this folder as its own.
    [ -z "${FAKE_AZ_HOLD_CWD:-}" ] || python3 -I -c 'import subprocess, sys
subprocess.Popen([sys.executable, "-c", "import time; time.sleep(5)"], creationflags=getattr(subprocess, "DETACHED_PROCESS", 0),
                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)' </dev/null >/dev/null 2>&1
    [ "$resource:$method" != "pullRequests:PATCH" ] || ! grep -q '"completed"' "$file" || touch "$TEST_TMP/completed"
    if [ "$resource:$method" = "policyConfigurations:GET" ]; then printf '{"value":%s}\n' "$FAKE_AZ_POLICIES"; exit 0; fi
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
    [[ "$output" != *s3cret* ]] || false
  done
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
  grep -q -- "--resource policyConfigurations" "$TEST_TMP/az-calls" || false
  grep -q -- "repositoryId=$GUID" "$TEST_TMP/az-calls"
}

@test "azure merge-methods: only enabled, blocking strategy policies count, intersected" {
  # Fails if a disabled or optional policy changes the methods, or two blocking policies are
  # not intersected.
  azure_fixture
  strategy='{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab","displayName":"Require a merge strategy"}'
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
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab","displayName":"Require a merge strategy"},"settings":{"allowRebase":true}}]' \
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
  printf 'Fix & ship %%PATH%% "now"\n' > "$TEST_TMP/title"; printf 'Body & %%COMSPEC%% ^ | text.\n' > "$TEST_TMP/body"
  FAKE_AZ_pullRequests_POST='{"pullRequestId":12}' \
    rm_az pr-create --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 12 ] || false
  ! grep -q 'ship' "$TEST_TMP/az-calls" || false
  body="$(cat "$TEST_TMP"/in-*-pullRequests-POST.json)"
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); assert d["isDraft"] is True and d["sourceRefName"]=="refs/heads/feature/x" and d["targetRefName"]=="refs/heads/main" and d["title"]=="Fix & ship %PATH% \"now\"" and d["description"]=="Body & %COMSPEC% ^ | text.", d' "$body"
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
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); c=d["comments"][0]["content"]; assert d["status"]=="closed" and c.startswith("<!-- phase-workflow review record -->") and sys.argv[2] in c and "the record" in c, d' "$post" "$SHA"
  existing='{"value":[{"id":31,"status":"closed","comments":[{"id":1,"content":"<!-- phase-workflow review record -->\nold"}]}]}'
  FAKE_AZ_pullRequestThreads_GET="$existing" \
    rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$SHA" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(ls "$TEST_TMP"/in-*-pullRequestThreads-POST.json | wc -l | tr -d ' ')" = 1 ] || false
  patch="$(cat "$TEST_TMP"/in-*-pullRequestThreadComments-PATCH.json)"
  python3 -c 'import json,sys; c=json.loads(sys.argv[1])["content"]; assert sys.argv[2] in c and "the record" in c, c' "$patch" "$SHA" || false
  grep -q 'threadId=31 commentId=1' "$TEST_TMP/az-calls"
}

# --- host detection and the phase-start discovery ----------------------------------------------

@test "host: origin's hostname picks GitHub or Azure DevOps exactly, and anything else is refused" {
  # Fails if the host is matched as a substring, or an unknown host falls through to one of them.
  azure_fixture
  for pair in "git@github.com:owner/name.git github" "https://github.com/owner/name azure-not" \
              "https://dev.azure.com/contoso/p/_git/r azure" "git@ssh.dev.azure.com:v3/contoso/p/r azure" \
              "https://contoso.visualstudio.com/p/_git/r azure" "contoso@vs-ssh.visualstudio.com:v3/contoso/p/r azure"; do
    set -- $pair
    git remote set-url origin "$1"
    run python3 -I -X utf8 "$RM_PY" host
    [ "$status" -eq 0 ] || { echo "$1: $output"; false; }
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
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab","displayName":"Require a merge strategy"},"settings":{"allowNoFastForward":true}}]' \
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

@test "azure pr-merge: a completion that fails after it is sent is a stop, and a queued one is pending" {
  # Fails if a PR left active with completionQueueTime after its merge failed is reported as
  # still completing, or a completion already queued is sent again.
  azure_fixture
  FAKE_AZ_PR_AFTER="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false,\"completionQueueTime\":\"2026-12-01T00:00:00Z\",\"mergeStatus\":\"conflicts\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"$(printf 'OPEN\t%s\tnone\t1' "$TIP")"* ]] || false
  [[ "$output" == *conflicts* ]] || false
  rm -f "$TEST_TMP"/in-*.json "$TEST_TMP/completed"
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false,\"completionQueueTime\":\"2026-12-01T00:00:00Z\",\"mergeStatus\":\"queued\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"$(printf 'OPEN\t%s\tcompleting\t0' "$TIP")"* ]] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null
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

# --- from the phase review, pass 1 -------------------------------------------------------------

@test "azure pr-checks: a pending reviewer policy stops at once; only a build or status is waited on" {
  # Fails if pr-checks waits out its deadline on a policy that needs a person, or stops instead
  # of waiting while a build is still running.
  azure_fixture
  start=$SECONDS
  FAKE_AZ_EVALUATIONS="[$(evaluation queued true true 'Minimum number of reviewers')]" \
    rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 300
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"WAITING ON Minimum number of reviewers"* ]] || false
  [ $((SECONDS - start)) -lt 20 ] || false
  rm -f "$TEST_TMP/evaluated"
  FAKE_AZ_EVALUATIONS="[$(evaluation queued true true Build),$(evaluation running true true Status)]" \
  FAKE_AZ_EVALUATIONS_LATER="[$(evaluation approved true true Build),$(evaluation approved true true Status)]" \
    rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 30 --poll-seconds 1
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(grep -c 'repos pr policy list' "$TEST_TMP/az-calls")" -ge 3 ]
}

@test "azure pr-checks: no blocking policy at all is said, not passed silently" {
  # Fails if an empty policy set looks the same as a passing one.
  azure_fixture
  FAKE_AZ_EVALUATIONS='[]' rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"no blocking branch policy"* ]]
}

@test "azure merge-methods: a legacy squash-only policy allows squash" {
  # Fails if the older policy form (useSquashMerge) is read as allowing nothing.
  azure_fixture
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"},"settings":{"useSquashMerge":true}}]' \
    rm_az merge-methods --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = squash ]
}

@test "azure pr-merge: after a past completion failed, a rerun with the blocker cleared completes" {
  # Fails if completionQueueTime from an earlier, failed completion stops every retry.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false,\"completionQueueTime\":\"2026-12-01T00:00:00Z\",\"mergeStatus\":\"rejectedByPolicy\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ls "$TEST_TMP"/in-*-pullRequests-PATCH.json
}

@test "azure pr-merge: a squash completes as squash, and a moved head sends nothing" {
  # Fails if squash is sent under another strategy, or a PR whose head is not the approved
  # one is completed.
  azure_fixture
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["completionOptions"]["mergeStrategy"])' "$(ls "$TEST_TMP"/in-*-pullRequests-PATCH.json)")" = squash ] || false
  rm -f "$TEST_TMP"/in-*.json "$TEST_TMP/completed"
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb --base main --settle-seconds 0
  [[ "$output" == *"$(printf 'OPEN\t%s\tnone\t1' "$TIP")"* ]] || false
  ! ls "$TEST_TMP"/in-*-pullRequests-PATCH.json 2>/dev/null
}

@test "azure pr-merge: a completed PR without a merge commit is not reported merged" {
  # Fails if status alone counts as a merge, so the release tag has no commit to point at.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"lastMergeCommit\":\{\"commitId\":\"abcdefabcdefabcdefabcdefabcdefabcdefabcd\"\},/}"
  [[ "$FAKE_AZ_PR" != *lastMergeCommit* ]] || false   # the fixture carries no merge commit
  touch "$TEST_TMP/completed"
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [[ "$output" != MERGED* ]] || { echo "$output"; false; }
  [[ "$output" == *completing* ]]
}

@test "azure writes refuse a PR from another repository" {
  # Fails if pr-ready, pr-merge or pr-publish-record acts on a PR number from another
  # repository in the organisation.
  azure_fixture
  export FAKE_AZ_PR="${FAKE_AZ_PR/\"repository\":{\"id\":\"$GUID\"/\"repository\":{\"id\":\"00000000-0000-0000-0000-000000000000\"}"
  printf 'r\n' > "$TEST_TMP/record.md"
  rm_az pr-ready --repo-id "$GUID" --pr 7
  [ "$status" -eq 1 ] || false
  rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [ "$status" -eq 1 ] || false
  rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$TIP" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 1 ] || false
  ! grep -q 'repos pr update' "$TEST_TMP/az-calls" || false
  ! ls "$TEST_TMP"/in-*.json 2>/dev/null
}

@test "azure pr-view: the head must match the branch's own ref, not one ending in the same name" {
  # Fails if ls-remote's tail match lets refs/heads/a/refs/heads/feature/x stand in for the
  # source branch.
  azure_fixture
  old="$(git rev-parse HEAD~1)"
  git push -q "$BARE" "$old:refs/heads/a/refs/heads/feature/x"
  FAKE_AZ_PR="${FAKE_AZ_PR/$TIP/$old}" rm_az pr-view --repo-id "$GUID" --pr 7 --fields headRefOid --settle-seconds 0
  [ "$status" -eq 1 ] || { echo "$output"; false; }
}

@test "azure pr-view: an abandoned PR with no head prints an empty head, and a missing draft flag is refused" {
  # Fails if a null lastMergeSourceCommit raises, or a PR without isDraft is read as ready.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"active\"/\"abandoned\"}"
  FAKE_AZ_PR="${FAKE_AZ_PR/\"lastMergeSourceCommit\":\{\"commitId\":\"$TIP\"\}/\"lastMergeSourceCommit\":null}" \
    rm_az pr-view --repo-id "$GUID" --pr 7 --fields state,headRefOid
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$(printf 'CLOSED\t')" ] || false
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true,/}" rm_az pr-view --repo-id "$GUID" --pr 7 --fields isDraft
  [ "$status" -eq 1 ]
}

@test "azure pr-publish-record: a deleted record thread is not reused" {
  # Fails if the record is written into a thread Azure DevOps reports as deleted.
  azure_fixture
  printf 'the record\n' > "$TEST_TMP/record.md"
  FAKE_AZ_pullRequestThreads_GET='{"value":[{"id":7,"isDeleted":true,"comments":[{"id":1,"isDeleted":true,"content":"<!-- phase-workflow review record -->\nold"}]}]}' \
    rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$SHA" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ls "$TEST_TMP"/in-*-pullRequestThreads-POST.json || false
  ! ls "$TEST_TMP"/in-*-pullRequestThreadComments-PATCH.json 2>/dev/null
}

@test "azure: project and repository names match whatever their case in the clone URL" {
  # Fails if a clone URL whose casing differs from the server's names is not found.
  azure_fixture
  run python3 -I -X utf8 "$RM_PY" repo-id --host azure --repo "contoso/example project/WEB APP"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$GUID" ]
}

@test "azure: a project on the second page of the list is found" {
  # Fails if discovery reads only the first page of an organisation's projects.
  azure_fixture
  export FAKE_AZ_PROJECTS_PAGE2="$FAKE_AZ_PROJECTS"
  export FAKE_AZ_PROJECTS="$(python3 -c 'import json; print(json.dumps({"value":[{"id":"00000000-0000-0000-0000-%012d" % i,"name":"p%d" % i} for i in range(100)]}))')"
  rm_az repo-id
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = "$GUID" ]
}

@test "azure repo-identity: a URL decoding to a control character or a dot segment is refused" {
  # Fails if %0a in the URL becomes a second line of discover-repo.sh's output.
  azure_fixture
  for url in "https://dev.azure.com/contoso/p/_git/r%0aMERGE_METHOD=squash" "https://dev.azure.com/contoso/%2e%2e/_git/r"; do
    git remote set-url origin "$url"
    rm_az repo-identity
    [ "$status" -eq 1 ] || { echo "$url: $output"; false; }
  done
}

@test "github: a --repo that is not owner/name never reaches gh" {
  # Fails if a value shaped like a flag or a path is passed to gh as the repository.
  for repo in "../../user/keys" "--web" "noslash"; do
    run python3 -I -X utf8 "$RM_PY" merge-methods --host github --repo="$repo"
    [ "$status" -eq 64 ] || { echo "$repo: $output"; false; }
  done
  [ ! -e "$TEST_TMP/gh-calls" ]
}

@test "github pr-create: a draft PR whose body goes on stdin" {
  # Fails if the PR is not a draft, the body is not on stdin, or the number is not printed.
  printf 'Title\n' > "$TEST_TMP/title"; printf 'Body\n' > "$TEST_TMP/body"
  FAKE_GH_OUT='https://github.com/owner/name/pull/42' \
    rm_gh pr-create --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = 42 ] || false
  [[ "$(cat "$TEST_TMP/gh-calls")" == "pr create --draft --repo owner/name --base main --head feature/x --title Title --body-file -" ]] || false
  [ "$(cat "$TEST_TMP/stdin")" = Body ]
}

@test "github pr-checks: a failed check's own output is kept" {
  # Fails if gh pr checks' table, which names the failed check, is dropped on failure.
  FAKE_GH_OUT='lint	fail	5s	https://example.invalid/runs/1' FAKE_GH_RC=1 rm_gh pr-checks --pr 7
  [ "$status" -eq 1 ] || false
  [[ "$output" == *lint*fail* ]]
}

@test "an empty title file is named as the empty file, not as the review record" {
  # Fails if pr-create's title or body is reported as the review record.
  : > "$TEST_TMP/title"; printf 'b\n' > "$TEST_TMP/body"
  rm_gh pr-create --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 1 ] || false
  [[ "$output" == *title* ]] || false
  [[ "$output" != *"review record"* ]]
}

@test "discover-repo.sh: any argument but --help is a usage error" {
  # Fails if extra arguments are ignored and discovery runs anyway.
  run bash "$(dirname "$RM_PY")/discover-repo.sh" "" --bogus
  [ "$status" -eq 64 ]
}

@test "merge.sh and release-tag.sh run end to end on Azure DevOps" {
  # Fails if a step script does not pass --host, --repo-id or a repository name with spaces
  # through to repo_manager.py: the merge must complete and the tag land on the merge commit.
  azure_fixture
  merge="$(git rev-parse HEAD~1)"
  FAKE_AZ_PR="${FAKE_AZ_PR/\"isDraft\":true/\"isDraft\":false}"
  export FAKE_AZ_PR="${FAKE_AZ_PR/abcdefabcdefabcdefabcdefabcdefabcdefabcd/$merge}"
  run bash "$(dirname "$RM_PY")/merge.sh" --merge-method merge --approved-sha "$TIP" --pr 7 \
    --repo "contoso/Example Project/web app" --phase-branch feature/x --default-branch main \
    --host azure --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *MERGED* ]] || false
  url="$(git remote get-url origin)"   # what the origin check compares
  run bash "$(dirname "$RM_PY")/release-tag.sh" --approved-sha "$TIP" --pr 7 \
    --repo "contoso/Example Project/web app" --tag v9.9.9 --origin-url "$url" --origin-push-url "$url" \
    --host azure --repo-id "$GUID"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$(git -C "$BARE" rev-parse 'v9.9.9^{commit}')" = "$merge" ]
}

# --- from the phase review, pass 2 -------------------------------------------------------------

@test "github: a --repo with a dot segment is refused, and the GitHub rule never judges an Azure DevOps repo" {
  # Fails if owner/.. or owner/. reaches gh as an API path, or an Azure DevOps --repo is refused
  # with the GitHub message.
  for repo in "owner/.." "owner/." "../name"; do
    run python3 -I -X utf8 "$RM_PY" merge-methods --host github --repo="$repo"
    [ "$status" -eq 64 ] || { echo "$repo: $output"; false; }
  done
  [ ! -e "$TEST_TMP/gh-calls" ] || false
  run python3 -I -X utf8 "$RM_PY" merge-methods --host azure --repo ".org/proj/repo" --repo-id 11111111-2222-3333-4444-555555555555
  [[ "$output" != *"owner/name on GitHub"* ]]
}

@test "azure pr-merge: an abandoned PR is a failed outcome" {
  # Fails if pr-merge reports success (exit field 0) for a PR it did not and cannot complete.
  azure_fixture
  FAKE_AZ_PR="${FAKE_AZ_PR/\"active\"/\"abandoned\"}" \
    rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 0
  [[ "$output" == *"$(printf 'CLOSED\t%s\tnone\t1' "$TIP")"* ]]
}

@test "azure pr-merge: a stale read right after the completion is waited through" {
  # Fails if the first read after an accepted completion, still showing the PR as it was, ends
  # the wait, so a completed merge is reported as not merged.
  azure_fixture
  FAKE_AZ_STALE_READS=1 rm_az pr-merge --repo-id "$GUID" --pr 7 --method squash --approved-sha "$TIP" --base main --settle-seconds 20 --poll-seconds 1
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [[ "$output" == *"$(printf 'MERGED\t%s\tnone\t0' "$TIP")"* ]]
}

@test "azure merge-methods: a strategy policy with no recognised setting is refused, not read as allowing merge" {
  # Fails if a blocking merge-strategy policy without allow* or useSquashMerge allows a method.
  azure_fixture
  FAKE_AZ_POLICIES='[{"isEnabled":true,"isBlocking":true,"type":{"id":"fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"},"settings":{"scope":[]}}]' \
    rm_az merge-methods --repo-id "$GUID"
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  grep -q 'policyType=fa4e907d-c16b-4a4c-9dfa-4916e5d171ab' "$TEST_TMP/az-calls"
}

@test "azure pr-checks: an answer that is not a list of policies is refused, not read as none" {
  # Fails if empty or malformed policy output is announced as "no blocking branch policy".
  azure_fixture
  FAKE_AZ_EVALUATIONS='' rm_az pr-checks --repo-id "$GUID" --pr 7 --wait-seconds 0
  [ "$status" -eq 1 ] || { echo "$output"; false; }
  [[ "$output" != *"no blocking branch policy"* ]]
}

@test "azure pr-publish-record: an open record thread is left open and a new closed one is posted" {
  # Fails if republishing closes a thread someone reopened to discuss the record.
  azure_fixture
  printf 'the record\n' > "$TEST_TMP/record.md"
  FAKE_AZ_pullRequestThreads_GET='{"value":[{"id":31,"status":"active","comments":[{"id":1,"content":"<!-- phase-workflow review record -->\nold"},{"id":2,"content":"I disagree with row 3"}]}]}' \
    rm_az pr-publish-record --repo-id "$GUID" --pr 7 --gate-sha "$SHA" --record-file "$TEST_TMP/record.md"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  ! ls "$TEST_TMP"/in-*-pullRequestThreads-PATCH.json 2>/dev/null || false
  ! ls "$TEST_TMP"/in-*-pullRequestThreadComments-PATCH.json 2>/dev/null || false
  ls "$TEST_TMP"/in-*-pullRequestThreads-POST.json
}

@test "github pr-checks: a failed check's links lose their query strings" {
  # Fails if a check URL's query, which can carry a short-lived token, reaches the output.
  FAKE_GH_OUT='ci	fail	5s	https://ci.example.invalid/run/1?token=s3cret' FAKE_GH_RC=1 rm_gh pr-checks --pr 7
  [ "$status" -eq 1 ] || false
  [[ "$output" == *ci.example.invalid/run/1* ]] || false
  [[ "$output" != *s3cret* ]]
}

@test "azure: every az call runs with telemetry collection off" {
  # Fails if az starts its detached telemetry upload, which on Windows holds the request folder
  # so it cannot be removed (WinError 32).
  azure_fixture
  printf 'T\n' > "$TEST_TMP/title"; printf 'B\n' > "$TEST_TMP/body"
  FAKE_AZ_pullRequests_POST='{"pullRequestId":12}' \
    rm_az pr-create --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  rm_az pr-ready --repo-id "$GUID" --pr 7
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ -s "$TEST_TMP/az-telemetry" ] || false
  [ -z "$(grep -vx false "$TEST_TMP/az-telemetry")" ] || { cat "$TEST_TMP/az-telemetry"; false; }
}

@test "azure: az runs in a private request folder, removed after the call" {
  # Fails if az runs in a shared folder such as /tmp, where python -m would import a module
  # another user planted there, or if the request folder is left behind.
  azure_fixture
  printf 'T\n' > "$TEST_TMP/title"; printf 'B\n' > "$TEST_TMP/body"
  FAKE_AZ_pullRequests_POST='{"pullRequestId":12}' \
    run --separate-stderr python3 -I -X utf8 "$RM_PY" pr-create --host azure --repo "contoso/Example Project/web app" \
    --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; echo "$stderr"; false; }
  cwd="$(tail -1 "$TEST_TMP/az-cwd")"
  shared="$(python3 -I -c 'import os, tempfile; print(os.path.realpath(tempfile.gettempdir()))')"
  [ "$(cd "$cwd" 2>/dev/null && pwd -P)" != "$shared" ] || { echo "az ran in $shared"; false; }
  [ ! -e "$cwd" ] || { echo "left: $cwd"; false; }
  [ -z "$stderr" ]
}

@test "azure: a request folder a child az still holds is left with a note, and az's answer stands" {
  # Fails if a step whose az call succeeded fails with WinError 32 because a detached child az
  # started (its telemetry upload) still holds the request folder, or if the body is left in it.
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) skip "only Windows refuses to remove a folder another process works in" ;; esac
  azure_fixture
  printf 'T\n' > "$TEST_TMP/title"; printf 'B\n' > "$TEST_TMP/body"
  FAKE_AZ_HOLD_CWD=1 FAKE_AZ_pullRequests_POST='{"pullRequestId":12}' \
    run --separate-stderr python3 -I -X utf8 "$RM_PY" pr-create --host azure --repo "contoso/Example Project/web app" \
    --repo-id "$GUID" --base main --head feature/x --title-file "$TEST_TMP/title" --body-file "$TEST_TMP/body"
  [ "$status" -eq 0 ] || { echo "$output"; echo "$stderr"; false; }
  [ "$output" = 12 ] || false
  [[ "$stderr" == *"note: could not remove "* ]] || { echo "$stderr"; false; }
  left="$(printf '%s\n' "$stderr" | sed -n 's/^note: could not remove \(.*\): .*/\1/p' | head -1)"
  [ -n "$left" ] || false
  [ ! -e "$(cygpath -u "$left")/body.json" ]
}

@test "a host CLI missing on Windows is named as no .exe or .cmd" {
  # Fails if Windows reports only "not installed" while an extensionless Git Bash az script
  # sits on PATH, which native Python cannot start.
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) skip "Windows program lookup" ;; esac
  mkdir -p "$TEST_TMP/only"; printf '#!/bin/bash\necho never\n' > "$TEST_TMP/only/az"; chmod +x "$TEST_TMP/only/az"
  py="$(command -v python3)"
  PATH="$TEST_TMP/only" run "$py" -I -X utf8 "$RM_PY" repo-id --host azure --repo "contoso/Example Project/web app"
  [ "$status" -ne 0 ] || false
  [[ "$output" == *"no az.exe or az.cmd on an absolute PATH entry (Git Bash scripts without an extension are not used)"* ]] || { echo "$output"; false; }
}

@test "a .cmd under a folder holding & and ^ runs through cmd.exe" {
  # Fails if the program path is refused for & or ^, or cmd.exe misreads them: inside the
  # quotes the path is given, both are plain characters (KI-171).
  case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) ;; *) skip "cmd.exe runs only on Windows" ;; esac
  dir="$TEST_TMP/R&D ^bin"; mkdir -p "$dir"
  printf '#!/bin/bash\necho "{\\"state\\":\\"OPEN\\"}"\n' > "$dir/gh"; chmod +x "$dir/gh"; win_shim "$dir/gh"
  py="$(command -v python3)"
  PATH="$dir:$(dirname "$py")" run "$py" -I -X utf8 "$RM_PY" pr-view --host github --repo owner/name --pr 7 --fields state
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  [ "$output" = OPEN ]
}

"""repo_manager.py: one PR and repository interface over GitHub (gh) and Azure DevOps (az).

    python3 -I -X utf8 repo_manager.py <operation> --host github|azure --repo REPO
                                       [--repo-id GUID] [--pr N] [operation flags]

Operations and what each prints:

    repo-identity        the repository as owner/name (GitHub) or org/project/repo (Azure DevOps)
    default-branch       the default branch name
    merge-methods        the allowed methods, space-separated, in the order squash, rebase, merge
    pr-create            --base B --head H --title-file F --body-file F; prints the PR number
    pr-view              --fields a,b,...; prints those fields tab-separated, as gh shows them
    pr-ready             marks a draft PR ready for review
    pr-checks            waits for the PR's checks; exit 0 when they pass
    pr-merge             --method M --approved-sha S; prints STATE, HEAD, PENDING and the merge
                         command's exit code, tab-separated
    pr-publish-record    --gate-sha S --record-file F; publishes the review record

pr-view keeps gh's field names and values (state OPEN, MERGED or CLOSED; booleans true and
false; mergeCommit as a SHA), so a caller compares them the same way on either host.

Exit 0 on success; 1 when the host refuses or answers something unexpected, with a reason on
stderr; 64 on usage.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys

METHODS = ("squash", "rebase", "merge")


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        print(f"{self.prog}: {message}", file=sys.stderr)
        raise SystemExit(64)   # the shell scripts that call this one use 64 for usage too


class Refused(Exception):
    """The host refused, or answered something this script cannot use."""


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


def run(argv: list[str], stdin: str | None = None) -> str:
    """Run a host CLI with an argument list (never a shell) and return its stdout."""
    exe = shutil.which(argv[0])
    if exe is None:
        raise Refused(f"{argv[0]} is not installed or not on PATH")
    done = subprocess.run([exe, *argv[1:]], input=stdin, capture_output=True, text=True,
                          encoding="utf-8", errors="replace")
    if done.returncode != 0:
        detail = done.stderr.strip() or f"exit {done.returncode}"
        raise Refused(f"{' '.join(argv[:2])} failed: {detail}")
    return done.stdout


def origin_url() -> str:
    """The fetch URL of origin in the current repository."""
    return run(["git", "remote", "get-url", "origin"]).strip()


def as_gh(value) -> str:
    """A JSON value as gh's --jq would print it: lowercase booleans, nothing for null."""
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


class GitHub:
    def __init__(self, repo: str):
        self.repo = repo

    def json(self, argv: list[str]):
        try:
            return json.loads(run(["gh", *argv]))
        except json.JSONDecodeError as exc:
            raise Refused(f"gh answered something that is not JSON: {exc}") from None

    def repo_identity(self) -> str:
        # From origin, not --repo, so a caller comparing the two learns whether they agree.
        return self.json(["repo", "view", origin_url(), "--json", "nameWithOwner"])["nameWithOwner"]

    def default_branch(self) -> str:
        return (self.json(["repo", "view", self.repo, "--json", "defaultBranchRef"])
                .get("defaultBranchRef") or {}).get("name") or ""

    def merge_methods(self) -> list[str]:
        settings = self.json(["api", f"repos/{self.repo}"])
        allowed = {"squash": "allow_squash_merge", "rebase": "allow_rebase_merge",
                   "merge": "allow_merge_commit"}
        return [m for m in METHODS if settings.get(allowed[m]) is True]

    def pr_create(self, base: str, head: str, title: str, body: str) -> str:
        url = run(["gh", "pr", "create", "--draft", "--repo", self.repo, "--base", base,
                   "--head", head, "--title", title, "--body-file", "-"], stdin=body).strip()
        number = url.rstrip("/").rsplit("/", 1)[-1]
        if not number.isdigit():
            raise Refused(f"gh pr create did not print a PR URL: {url}")
        return number

    def pr_view(self, pr: str, fields: list[str]) -> list[str]:
        data = self.json(["pr", "view", pr, "-R", self.repo, "--json", ",".join(fields)])
        values = []
        for field in fields:
            if field not in data:
                raise Refused(f"gh did not return {field}")
            value = data[field]
            if field == "mergeCommit":
                value = (value or {}).get("oid")
            values.append(as_gh(value))
        return values

    def pr_ready(self, pr: str) -> None:
        run(["gh", "pr", "ready", pr, "-R", self.repo])

    def pr_checks(self, pr: str) -> None:
        run(["gh", "pr", "checks", pr, "-R", self.repo, "--watch"])

    def pr_merge(self, pr: str, method: str, approved_sha: str) -> list[str]:
        rc = 0
        try:
            run(["gh", "pr", "merge", pr, "-R", self.repo, f"--{method}",
                 "--match-head-commit", approved_sha])
        except Refused as exc:
            print(exc, file=sys.stderr)
            rc = 1
        owner, name = self.repo.split("/", 1)
        query = ("query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,"
                 "name:$name){pullRequest(number:$number){state headRefOid "
                 "mergeQueueEntry{position} autoMergeRequest{enabledAt}}}}")
        data = self.json(["api", "graphql", "-F", f"owner={owner}", "-F", f"name={name}",
                          "-F", f"number={pr}", "-f", f"query={query}"])
        pull = data["data"]["repository"]["pullRequest"]
        if pull.get("mergeQueueEntry") is not None:
            pending = "queued"
        elif pull.get("autoMergeRequest") is not None:
            pending = "auto"
        else:
            pending = "none"
        return [pull["state"], pull["headRefOid"], pending, str(rc)]

    def pr_publish_record(self, pr: str, gate_sha: str, record: str) -> None:
        run(["gh", "pr", "edit", pr, "-R", self.repo, "--body-file", "-"],
            stdin=f"Review record for {gate_sha}.\n\n{record}\n")


class AzureDevOps:
    def __init__(self, repo: str, repo_id: str | None):
        self.repo, self.repo_id = repo, repo_id

    def __getattr__(self, name):
        raise Refused("Azure DevOps support is not built yet")


def read_record(path: str) -> str:
    try:
        with open(path, encoding="utf-8") as f:
            record = f.read().rstrip("\n")
    except OSError as exc:
        raise Refused(f"cannot read the review record: {exc}") from None
    if not record.strip():
        raise Refused("the review record is empty")
    return record


def parse(argv: list[str]) -> argparse.Namespace:
    ap = Parser(prog="repo_manager.py")
    ap.add_argument("operation", choices=["repo-identity", "default-branch", "merge-methods",
                                          "pr-create", "pr-view", "pr-ready", "pr-checks",
                                          "pr-merge", "pr-publish-record"])
    ap.add_argument("--host", choices=["github", "azure"], default="github")
    ap.add_argument("--repo", required=True)
    ap.add_argument("--repo-id")
    ap.add_argument("--pr")
    ap.add_argument("--fields")
    ap.add_argument("--method")
    ap.add_argument("--approved-sha")
    ap.add_argument("--gate-sha")
    ap.add_argument("--record-file")
    ap.add_argument("--base")
    ap.add_argument("--head")
    ap.add_argument("--title-file")
    ap.add_argument("--body-file")
    args = ap.parse_args(argv)
    # Values that reach a host CLI as arguments are checked here, so none can pass for a flag.
    if args.pr is not None and not re.fullmatch(r"[1-9][0-9]*", args.pr):
        ap.error("--pr must be a PR number")
    if args.fields is not None and not re.fullmatch(r"[A-Za-z]+(,[A-Za-z]+)*", args.fields):
        ap.error("--fields must be comma-separated field names")
    for name in ("approved_sha", "gate_sha"):
        value = getattr(args, name)
        if value is not None and not re.fullmatch(r"[0-9a-f]{7,64}", value):
            ap.error(f"--{name.replace('_', '-')} must be a commit SHA")
    needs = {"pr-create": ["base", "head", "title_file", "body_file"], "pr-view": ["pr", "fields"],
             "pr-ready": ["pr"], "pr-checks": ["pr"], "pr-merge": ["pr", "method", "approved_sha"],
             "pr-publish-record": ["pr", "gate_sha", "record_file"]}
    missing = [n for n in needs.get(args.operation, []) if getattr(args, n) is None]
    if missing:
        ap.error(f"{args.operation} needs --{', --'.join(m.replace('_', '-') for m in missing)}")
    return args


def main(argv: list[str]) -> int:
    utf8_stdio()
    args = parse(argv)
    host = GitHub(args.repo) if args.host == "github" else AzureDevOps(args.repo, args.repo_id)
    try:
        op = args.operation
        if op == "repo-identity":
            print(host.repo_identity())
        elif op == "default-branch":
            print(host.default_branch())
        elif op == "merge-methods":
            print(" ".join(host.merge_methods()))
        elif op == "pr-create":
            print(host.pr_create(args.base, args.head, read_record(args.title_file),
                                 read_record(args.body_file)))
        elif op == "pr-view":
            print("\t".join(host.pr_view(args.pr, args.fields.split(","))))
        elif op == "pr-ready":
            host.pr_ready(args.pr)
        elif op == "pr-checks":
            host.pr_checks(args.pr)
        elif op == "pr-merge":
            if args.method not in METHODS:
                raise Refused(f"unknown merge method: {args.method}")
            print("\t".join(host.pr_merge(args.pr, args.method, args.approved_sha)))
        elif op == "pr-publish-record":
            host.pr_publish_record(args.pr, args.gate_sha, read_record(args.record_file))
    except (Refused, KeyError, TypeError) as exc:
        print(f"repo_manager: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))

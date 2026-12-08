"""repo_manager.py: one PR and repository interface over GitHub (gh) and Azure DevOps (az).

    python3 -I -X utf8 repo_manager.py <operation> --host github|azure --repo REPO
                                       [--repo-id GUID] [--pr N] [operation flags]

Operations and what each prints:

    host                 github or azure, from origin's URL; anything else is refused
    repo-identity        origin's repository as owner/name (GitHub) or org/project/repo (Azure
                         DevOps), read from the origin URL
    repo-id              Azure DevOps only: the repository's GUID, which every later call names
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

Azure DevOps calls name the organisation and the repository GUID, never a project or
repository name: names can hold spaces, and on Windows az is a .cmd that cmd.exe parses. Every
argument passed to az is checked to be a plain token, and free text goes in a file.


Exit 0 on success; 1 when the host refuses or answers something unexpected, with a reason on
stderr; 64 on usage.
"""

from __future__ import annotations

import argparse
import json
import ntpath
import re
import shutil
import os
import subprocess
import sys
import tempfile
import time
import urllib.parse

METHODS = ("squash", "rebase", "merge")
WINDOWS = os.name == "nt"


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


# What may reach az's command line: no spaces, quotes or cmd.exe metacharacters (& | < > ^ % !).
AZ_TOKEN = re.compile(r"[A-Za-z0-9._:/=@+~,-]+")


def fully_qualified(folder: str) -> bool:
    """A PATH entry that names one folder wherever the process runs.

    On Windows `\\tools` (the current drive) and `C:tools` (the current folder on C:) do not,
    though os.path.isabs() accepts the first before Python 3.13. deadline.py keeps a copy, since
    neither module imports a sibling.
    """
    if not WINDOWS:
        return os.path.isabs(folder)
    drive, rest = ntpath.splitdrive(folder)
    if drive.startswith(("\\\\", "//")):
        return True
    return len(drive) == 2 and rest.startswith(("\\", "/"))


def path_folders() -> list[str]:
    """PATH's fully qualified entries. A quoted Windows entry, as installers write one holding
    spaces, is read without its quotes. deadline.py keeps a copy."""
    folders = []
    for entry in os.environ.get("PATH", "").split(";" if WINDOWS else os.pathsep):
        entry = entry.strip('"') if WINDOWS else entry
        if entry and fully_qualified(entry):
            folders.append(entry)
    return folders


def find_program(name: str) -> str | None:
    """The program's absolute path, from fully qualified PATH entries only. On Windows,
    shutil.which() also searches the current folder (Python 3.9 to 3.11 always), so a program
    planted in the repository could stand in for the host CLI."""
    folders = path_folders()
    if not WINDOWS:
        return shutil.which(name, path=os.pathsep.join(folders))
    exts = [""] + [e for e in os.environ.get("PATHEXT", ".COM;.EXE;.BAT;.CMD").split(";") if e]
    for folder in folders:
        for ext in exts if not os.path.splitext(name)[1] else [""]:
            candidate = os.path.join(folder, name + ext)
            if (ext or os.path.splitext(name)[1]) and os.path.isfile(candidate):
                return candidate
    return None


def run(argv: list[str], stdin: str | None = None, cwd: str | None = None) -> str:
    """Run a host CLI and return its stdout. Never through a shell, except cmd.exe for a .cmd."""
    exe = find_program(argv[0])
    if exe is None:
        if os.name == "nt":
            raise Refused(f"no {argv[0]}.exe or {argv[0]}.cmd on an absolute PATH entry "
                          "(Git Bash scripts without an extension are not used)")
        raise Refused(f"{argv[0]} is not installed or not on an absolute PATH entry")
    command: list[str] | str = [exe, *argv[1:]]
    if exe.lower().endswith((".cmd", ".bat")):
        # Windows runs a .cmd only through cmd.exe, which re-parses the line; so every
        # argument must be a plain token, checked here, and the path is quoted for its spaces.
        bad = [a for a in argv[1:] if not AZ_TOKEN.fullmatch(a)]
        if bad:
            raise Refused(f"refusing to pass {bad[0]!r} to {argv[0]} through cmd.exe")
        if any(c in exe for c in "%!"):   # cmd.exe expands them inside the quotes too
            raise Refused(f"refusing to run {exe} through cmd.exe: its path holds a character cmd.exe expands")
        system_cmd = os.path.join(os.environ.get("SystemRoot") or r"C:\Windows", "System32", "cmd.exe")
        command = f'"{system_cmd}" /d /s /c ""{exe}" {" ".join(argv[1:])}"'
    # Bytes, not text: in text mode Windows would turn each \n of stdin into \r\n.
    done = subprocess.run(command, input=None if stdin is None else stdin.encode("utf-8"),
                          capture_output=True, cwd=cwd)
    out = done.stdout.decode("utf-8", errors="replace").replace("\r\n", "\n")
    if done.returncode != 0:
        # Both streams: gh pr checks, for one, names the failed check on stdout. A URL keeps
        # its host and path but loses its query, which can carry a short-lived token.
        detail = "\n".join(s for s in (done.stderr.decode("utf-8", errors="replace").strip(),
                                         out.strip()) if s) or f"exit {done.returncode}"
        detail = re.sub(r"(https?://[^\s?#]+)[?#]\S*", r"\1", detail)
        raise Refused(f"{' '.join(argv[:2])} failed: {detail}")
    return out


def remove_request_folder(path: str) -> None:
    """Remove invoke()'s request folder. az has answered by now, so a folder another process
    still holds (on Windows, a child az left running in it) is left with a note: failing here
    would report a write that happened as one that did not. Windows lets the files inside go,
    so what stays is the empty folder."""
    for attempt in range(3):
        try:
            shutil.rmtree(path)
            return
        except FileNotFoundError:
            return
        except OSError as exc:
            reason = exc
            if attempt < 2:
                time.sleep(0.2)
    print(f"note: could not remove {path}: {reason}", file=sys.stderr)


def origin_url() -> str:
    """origin's URL as configured, before any url.<base>.insteadOf rewrite."""
    return run(["git", "config", "--get", "remote.origin.url"]).strip()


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

    def pr_checks(self, pr: str, wait_seconds: float) -> None:
        # wait_seconds bounds Azure DevOps' polling; gh pr checks --watch keeps its own pace.
        run(["gh", "pr", "checks", pr, "-R", self.repo, "--watch"])

    def pr_merge(self, pr: str, method: str, approved_sha: str, base: str | None) -> list[str]:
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


def github_identity() -> str:
    """owner/name of origin, as gh resolves it. From origin, not --repo, so a caller comparing
    the two learns whether they agree."""
    return GitHub("").json(["repo", "view", origin_url(), "--json", "nameWithOwner"])["nameWithOwner"]


def host_of(url: str) -> str:
    """github or azure, by origin's exact hostname; Refused for any other host."""
    if re.fullmatch(r"[^@/]+@github\.com:[^/]+/[^/]+", url.strip()):
        return "github"
    try:
        azure_identity(url)
        return "azure"
    except Refused:
        pass
    parsed = urllib.parse.urlsplit(url.strip())
    if parsed.scheme in ("https", "ssh") and (parsed.hostname or "").lower() == "github.com":
        return "github"
    raise Refused("origin is neither a GitHub nor an Azure DevOps repository")


def azure_identity(url: str) -> str:
    """org/project/repo from an Azure DevOps clone URL, decoded; Refused for any other host."""
    url = url.strip()
    scp = re.fullmatch(r"[^@/]+@(?:ssh\.dev\.azure\.com|vs-ssh\.visualstudio\.com):v3/([^/]+)/([^/]+)/([^/]+?)/?", url)
    if scp:
        parts = list(scp.groups())
    else:
        parsed = urllib.parse.urlsplit(url)
        host = (parsed.hostname or "").lower()
        path = [p for p in parsed.path.split("/") if p]
        if parsed.scheme == "https" and host == "dev.azure.com" and len(path) == 4 and path[2] == "_git":
            parts = [path[0], path[1], path[3]]
        elif parsed.scheme == "https" and host.endswith(".visualstudio.com") and host.count(".") == 2:
            if path[:1] == ["DefaultCollection"]:
                path = path[1:]
            if len(path) != 3 or path[1] != "_git":
                raise Refused("not an Azure DevOps repository URL")
            parts = [host.split(".")[0], path[0], path[2]]
        elif parsed.scheme == "ssh" and host == "ssh.dev.azure.com" and len(path) == 4 and path[0] == "v3":
            parts = path[1:]
        else:
            raise Refused("origin is not an Azure DevOps repository URL")
    parts = [urllib.parse.unquote(p) for p in parts]
    if parts[2].endswith(".git"):
        parts[2] = parts[2][:-4]
    if (not all(parts) or any("/" in p or p in (".", "..") for p in parts)
            or any(ord(c) < 32 or ord(c) == 127 for p in parts for c in p)):
        raise Refused("origin is not an Azure DevOps repository URL")
    return "/".join(parts)


class AzureDevOps:
    # Each method used here: its setting in a merge-strategy policy, and its completion name.
    STRATEGY = {"squash": "allowSquash", "merge": "allowNoFastForward"}
    COMPLETION = {"squash": "squash", "merge": "noFastForward"}
    STATES = {"active": "OPEN", "completed": "MERGED", "abandoned": "CLOSED"}
    # The "Require a merge strategy" policy type, the same id in every organisation.
    MERGE_STRATEGY_TYPE = "fa4e907d-c16b-4a4c-9dfa-4916e5d171ab"
    # mergeStatus values that end a completion attempt: the PR can be completed again.
    FAILED = ("conflicts", "failure", "rejectedByPolicy")
    PAGE = 100

    def __init__(self, repo: str, repo_id: str | None, settle_seconds: float = 10):
        parts = repo.split("/")
        if len(parts) != 3 or not all(parts):
            raise Refused("an Azure DevOps --repo is org/project/repo")
        self.org, self.project, self.name = parts
        self.repo_id, self.settle_seconds = repo_id, settle_seconds
        if not AZ_TOKEN.fullmatch(self.org):
            raise Refused(f"not an organisation name: {self.org!r}")
        self.org_url = f"https://dev.azure.com/{self.org}"

    def az(self, *args: str, cwd: str | None = None):
        """An az call bound to the organisation, with folder detection off, answering JSON."""
        argv = ["az", *args, "--org", self.org_url, "--detect", "false", "--output", "json"]
        bad = [a for a in argv[1:] if not AZ_TOKEN.fullmatch(a)]
        if bad:   # checked on every platform, so a test on macOS catches what Windows would refuse
            raise Refused(f"refusing to pass {bad[0]!r} to az")
        # Telemetry off: its upload is a detached child that outlives az, and on Windows it holds
        # the request folder invoke() runs az in, so the folder cannot be removed. Set here, not
        # passed as env=, which on Windows would hand az every other name in upper case.
        os.environ["AZURE_CORE_COLLECT_TELEMETRY"] = "false"
        out = run(argv, cwd=cwd)
        if not out.strip():
            return {}
        try:
            return json.loads(out)
        except json.JSONDecodeError as exc:
            raise Refused(f"az answered something that is not JSON: {exc}") from None

    def invoke(self, method: str, resource: str, payload: dict | None = None,
               query: dict | None = None, **route):
        """A REST call through az devops invoke. az runs in a private temporary folder, never a
        shared one (python -m puts its working folder on sys.path), and the body goes in a file
        there, named relative to it, so no text and no path with spaces is an argument."""
        args = ["devops", "invoke", "--area", "git", "--resource", resource,
                "--route-parameters", *(f"{k}={v}" for k, v in route.items()),
                "--http-method", method, "--api-version", "7.1"]
        if query:
            args += ["--query-parameters", *(f"{k}={v}" for k, v in query.items())]
        folder = tempfile.mkdtemp()
        try:
            if payload is not None:
                with open(os.path.join(folder, "body.json"), "w", encoding="utf-8", newline="\n") as f:
                    json.dump(payload, f)
                args += ["--in-file", "body.json"]
            return self.az(*args, cwd=folder)
        finally:
            remove_request_folder(folder)

    def project_id(self) -> str:
        # Clone URLs ignore case, so a project is matched whatever its case; every page is read.
        found, skip = [], 0
        while True:
            page = self.az("devops", "project", "list", "--top", str(self.PAGE),
                           "--skip", str(skip)).get("value", [])
            found += [p["id"] for p in page if (p.get("name") or "").casefold() == self.project.casefold()]
            if len(page) < self.PAGE:
                break
            skip += self.PAGE
        if len(found) != 1:
            raise Refused(f"project {self.project!r} not found in {self.org}")
        return found[0]

    def repository(self) -> dict:
        repos = self.az("repos", "list", "--project", self.project_id())
        found = [r for r in repos if (r.get("name") or "").casefold() == self.name.casefold()
                 and (self.repo_id is None or r.get("id") == self.repo_id)]
        if len(found) != 1:
            raise Refused(f"repository {self.name!r} not found in {self.project}"
                          + (f" with id {self.repo_id}" if self.repo_id else ""))
        return found[0]

    def repo_id_of(self) -> str:
        return self.repository()["id"]

    def default_branch(self) -> str:
        return strip_heads(self.repository().get("defaultBranch") or "")

    def merge_methods(self) -> list[str]:
        repo = self.repository()
        # The effective policies for the branch, including those set on the project or a branch
        # prefix, which the per-branch policy list leaves out.
        policies = self.invoke("GET", "policyConfigurations", query={
            "repositoryId": repo["id"], "refName": repo["defaultBranch"],
            "policyType": self.MERGE_STRATEGY_TYPE}, project=repo["project"]["id"]).get("value", [])
        strategies = [self.strategy_settings(p.get("settings") or {}) for p in policies
                      if p.get("isEnabled") is True and p.get("isBlocking") is True
                      and (p.get("type") or {}).get("id") == self.MERGE_STRATEGY_TYPE]
        allowed = [m for m in ("squash", "merge")
                   if all(s.get(self.STRATEGY[m]) is True for s in strategies)]
        if not allowed:
            raise Refused("the default branch allows no squash or merge-commit completion "
                          "(rebase rewrites the source branch, so it is never chosen)")
        return allowed

    @staticmethod
    def strategy_settings(settings: dict) -> dict:
        """A merge-strategy policy's settings; the older form has only useSquashMerge."""
        if any(k.startswith("allow") for k in settings):
            return settings
        if isinstance(settings.get("useSquashMerge"), bool):
            squash = settings["useSquashMerge"]
            return {"allowSquash": squash, "allowNoFastForward": not squash}
        return {}   # nothing recognised: the policy allows no method this script can name

    def pull_request(self, pr: str) -> dict:
        data = self.az("repos", "pr", "show", "--id", pr)
        if (data.get("repository") or {}).get("id") != self.repo_id:
            raise Refused(f"PR {pr} is not in repository {self.repo_id}")
        return data

    def source_tip(self, ref: str) -> str:
        if not re.fullmatch(r"refs/heads/[\w./-]+", ref):
            raise Refused(f"unexpected source ref: {ref!r}")
        # ls-remote matches ref tails, so only the line naming this exact ref counts.
        tips = [line.split("\t", 1)[0] for line in run(["git", "ls-remote", "origin", ref]).splitlines()
                if line.split("\t", 1)[-1] == ref]
        return tips[0] if len(tips) == 1 else ""

    def pr_view(self, pr: str, fields: list[str]) -> list[str]:
        data = self.pull_request(pr)
        if "headRefOid" in fields and data.get("status") == "active":
            # lastMergeSourceCommit can lag a push, so it must agree with the branch tip. A
            # closed PR's head is settled, and cleanup may already have deleted its branch.
            deadline = time.monotonic() + self.settle_seconds
            while True:
                head = head_of(data)
                if head and head == self.source_tip(data.get("sourceRefName") or ""):
                    break
                if time.monotonic() >= deadline:
                    raise Refused(f"PR {pr}'s head {head or '(none)'} does not match its branch tip")
                time.sleep(2)
                data = self.pull_request(pr)
        values = []
        for field in fields:
            if field == "state":
                value = self.STATES.get(data.get("status"))
                if value is None:
                    raise Refused(f"unknown PR status: {data.get('status')!r}")
            elif field == "isDraft":
                value = data.get("isDraft")
                if not isinstance(value, bool):
                    raise Refused(f"PR {pr} does not say whether it is a draft")
            elif field == "headRefName":
                value = strip_heads(data.get("sourceRefName") or "")
            elif field == "baseRefName":
                value = strip_heads(data.get("targetRefName") or "")
            elif field == "isCrossRepository":
                value = data.get("forkSource") is not None
            elif field == "headRefOid":
                value = head_of(data)
            elif field == "mergeCommit":
                value = ((data.get("lastMergeCommit") or {}).get("commitId")
                         if data.get("status") == "completed" else None)
            else:
                raise Refused(f"pr-view has no Azure DevOps mapping for {field}")
            values.append(as_gh(value))
        return values

    def route(self, data: dict, pr: str) -> dict:
        return {"project": data["repository"]["project"]["id"], "repositoryId": self.repo_id,
                "pullRequestId": pr}

    def pr_create(self, base: str, head: str, title: str, body: str) -> str:
        if len(body) > 4000:
            raise Refused(f"the PR description is {len(body)} characters; Azure DevOps takes 4,000")
        for ref in (base, head):
            if not re.fullmatch(r"[\w./-]+", ref) or ".." in ref:
                raise Refused(f"not a branch name: {ref!r}")
        repo = self.repository()
        made = self.invoke("POST", "pullRequests",
                           {"sourceRefName": f"refs/heads/{head}", "targetRefName": f"refs/heads/{base}",
                            "title": title, "description": body, "isDraft": True},
                           project=repo["project"]["id"], repositoryId=repo["id"])
        number = made.get("pullRequestId")
        if not isinstance(number, int):
            raise Refused("Azure DevOps did not return a PR number")
        return str(number)

    def pr_ready(self, pr: str) -> None:
        self.pull_request(pr)
        self.az("repos", "pr", "update", "--id", pr, "--draft", "false")

    # Policies a machine settles, by type id (Build, Status) and by name: worth waiting for
    # while queued. Any other queued policy needs a person; a running one is waited on.
    AUTOMATED = {"0609b952-1397-4640-95ec-e00a01b2c241", "cbdc66da-9728-4af8-aada-9a5a32e4a226",
                 "Build", "Status"}

    def policy_state(self, pr: str) -> tuple[list[str], list[str], list[str]]:
        """The enabled, blocking policies still pending (all, and those needing a person), and
        those that stop the merge."""
        waiting, people, stopped = [], [], []
        evaluations = self.az("repos", "pr", "policy", "list", "--id", pr)
        if not isinstance(evaluations, list):
            raise Refused("az did not return the PR's policy evaluations")
        self.blocking_policies = sum(1 for e in evaluations
                                     if (e.get("configuration") or {}).get("isBlocking") is True
                                     and (e.get("configuration") or {}).get("isEnabled") is True)
        for evaluation in evaluations:
            conf = evaluation.get("configuration") or {}
            if conf.get("isEnabled") is not True or conf.get("isBlocking") is not True:
                continue
            name = (conf.get("type") or {}).get("displayName") or "a policy"
            status = evaluation.get("status")
            if status in ("approved", "notApplicable"):
                continue
            if status in ("queued", "running"):
                waiting.append(name)
                kind = {(conf.get("type") or {}).get("id"), name}
                if status == "queued" and not kind & self.AUTOMATED:
                    people.append(name)
            elif status in ("rejected", "broken"):
                stopped.append(f"REJECTED {name}")
            else:
                stopped.append(f"UNKNOWN STATE {status!r} for {name}")
        return waiting, people, stopped

    def pr_checks(self, pr: str, wait_seconds: float, poll_seconds: float = 30) -> None:
        self.pull_request(pr)
        deadline = time.monotonic() + wait_seconds
        while True:
            waiting, people, stopped = self.policy_state(pr)
            if stopped:
                raise Refused("; ".join(stopped))
            if not waiting:
                if not self.blocking_policies:
                    # Not the same as passing: the repository's requirements say whether that is right.
                    print("no blocking branch policy on this PR", file=sys.stderr)
                return
            remaining = deadline - time.monotonic()
            if people or remaining <= 0:
                raise Refused(f"WAITING ON {', '.join(people or waiting)}")
            time.sleep(min(poll_seconds, remaining))

    @staticmethod
    def check_target(data: dict, base: str) -> None:
        if strip_heads(data.get("targetRefName") or "") != base:
            raise Refused(f"the PR targets {data.get('targetRefName')}, not {base}")

    def pr_merge(self, pr: str, method: str, approved_sha: str, base: str,
                 poll_seconds: float = 5) -> list[str]:
        if method not in self.STRATEGY:
            raise Refused(f"Azure DevOps {method} is not used: it rewrites the source branch")
        data = self.pull_request(pr)
        head = head_of(data)
        self.check_target(data, base)
        if data.get("status") != "active" or self.in_flight(data):
            # A rerun after a lost response: completed, or already completing, is success.
            done = data.get("status") == "completed" or self.in_flight(data)
            return self.outcome(data, 0 if done else 1)
        if data.get("mergeStatus") in self.FAILED:
            # completionQueueTime stays set after a completion fails; with the blocker gone,
            # the policies below decide whether to complete again.
            print(f"the last completion failed ({data.get('mergeStatus')}); trying again",
                  file=sys.stderr)
        waiting, _, stopped = self.policy_state(pr)
        if waiting or stopped:
            print("; ".join(stopped + [f"WAITING ON {w}" for w in waiting]), file=sys.stderr)
            return ["OPEN", head, "policy", "1"]
        if head != approved_sha:
            return ["OPEN", head, "none", "1"]
        before = (data.get("completionQueueTime"), data.get("mergeStatus"))
        rc = 0
        try:
            # Azure DevOps refuses the completion when lastMergeSourceCommit is not the head:
            # the --match-head-commit of this host.
            self.invoke("PATCH", "pullRequests",
                        {"status": "completed", "lastMergeSourceCommit": {"commitId": approved_sha},
                         "completionOptions": {"mergeStrategy": self.COMPLETION[method],
                                               "deleteSourceBranch": False, "bypassPolicy": False}},
                        **self.route(data, pr))
        except Refused as exc:
            print(exc, file=sys.stderr)
            rc = 1
        deadline = time.monotonic() + self.settle_seconds
        while True:
            data = self.pull_request(pr)
            # After an accepted request, a read that still shows the PR as it was before is
            # stale, not an answer: keep reading until it changes or the time is up.
            stale = rc == 0 and data.get("status") == "active" and (
                data.get("completionQueueTime"), data.get("mergeStatus")) == before
            if (not stale and not self.in_flight(data)) or time.monotonic() >= deadline:
                break
            time.sleep(poll_seconds)
        self.check_target(data, base)
        return self.outcome(data, rc)

    def in_flight(self, data: dict) -> bool:
        """A completion queued or running: not finished, and not failed."""
        if data.get("status") == "completed":
            return not (data.get("lastMergeCommit") or {}).get("commitId")
        return (data.get("status") == "active" and bool(data.get("completionQueueTime"))
                and data.get("mergeStatus") not in self.FAILED)

    def outcome(self, data: dict, rc: int) -> list[str]:
        """STATE, HEAD, PENDING and the exit code. MERGED only with a merge commit to tag."""
        head = head_of(data)
        if self.in_flight(data):
            return ["OPEN", head, "completing", str(rc)]
        if data.get("status") == "active" and data.get("mergeStatus") in self.FAILED:
            print(f"the completion failed: {data.get('mergeStatus')}", file=sys.stderr)
            return ["OPEN", head, "none", "1"]
        state = self.STATES.get(data.get("status"))
        if state is None:
            raise Refused(f"unknown PR status: {data.get('status')!r}")
        return [state, head, "none", str(rc if state != "CLOSED" else 1)]

    MARKER = "<!-- phase-workflow review record -->"

    def pr_publish_record(self, pr: str, gate_sha: str, record: str) -> None:
        route = self.route(self.pull_request(pr), pr)
        content = f"{self.MARKER}\nReview record for {gate_sha}.\n\n{record}\n"
        threads = self.invoke("GET", "pullRequestThreads", **route).get("value", [])
        # Only a closed record thread is updated. One someone reopened is a discussion, left
        # as it is; the record then goes in a new closed thread.
        mine = [th for th in threads if not th.get("isDeleted") and th.get("status") == "closed"
                and not (th.get("comments") or [{}])[0].get("isDeleted")
                and ((th.get("comments") or [{}])[0].get("content") or "").startswith(self.MARKER)]
        if mine:
            comment = mine[0]["comments"][0]
            self.invoke("PATCH", "pullRequestThreadComments", {"content": content},
                        **route, threadId=mine[0]["id"], commentId=comment["id"])
        else:
            # Closed from the start, so a comment-resolution policy never waits on it.
            self.invoke("POST", "pullRequestThreads",
                        {"comments": [{"parentCommentId": 0, "content": content, "commentType": 1}],
                         "status": "closed"}, **route)


def head_of(data: dict) -> str:
    """An Azure DevOps PR's head: the source commit of its last merge, or empty."""
    return (data.get("lastMergeSourceCommit") or {}).get("commitId") or ""


def strip_heads(ref: str) -> str:
    return ref[len("refs/heads/"):] if ref.startswith("refs/heads/") else ref


def read_record(path: str, what: str = "the review record") -> str:
    try:
        with open(path, encoding="utf-8") as f:
            record = f.read().rstrip("\n")
    except (OSError, ValueError) as exc:   # ValueError: not UTF-8
        raise Refused(f"cannot read {path}: {exc}") from None
    if not record.strip():
        raise Refused(f"{what} ({path}) is empty")
    return record


def parse(argv: list[str]) -> argparse.Namespace:
    ap = Parser(prog="repo_manager.py")
    ap.add_argument("operation", choices=["host", "repo-identity", "repo-id", "default-branch", "merge-methods",
                                          "pr-create", "pr-view", "pr-ready", "pr-checks",
                                          "pr-merge", "pr-publish-record"])
    ap.add_argument("--host", choices=["github", "azure", ""], default="github")
    ap.add_argument("--repo")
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
    ap.add_argument("--settle-seconds", type=float, default=10,
                    help="Azure DevOps: how long a PR head may lag its branch tip")
    ap.add_argument("--wait-seconds", type=float, default=1800,
                    help="Azure DevOps pr-checks: how long to wait for pending policies")
    ap.add_argument("--poll-seconds", type=float, default=None,
                    help="Azure DevOps: the pause between reads (default 30 for checks, 5 for merge)")
    args = ap.parse_args(argv)
    # A GitHub phase records an empty REPO_ID, and an older record no HOST at all.
    args.host = args.host or "github"
    args.repo_id = args.repo_id or None
    # Values that reach a host CLI as arguments are checked here, so none can pass for a flag.
    if args.pr is not None and not re.fullmatch(r"[1-9][0-9]*", args.pr):
        ap.error("--pr must be a PR number")
    if args.fields is not None and not re.fullmatch(r"[A-Za-z]+(,[A-Za-z]+)*", args.fields):
        ap.error("--fields must be comma-separated field names")
    for name in ("approved_sha", "gate_sha"):
        value = getattr(args, name)
        if value is not None and not re.fullmatch(r"[0-9a-f]{7,64}", value):
            ap.error(f"--{name.replace('_', '-')} must be a commit SHA")
    op = args.operation
    required = {"pr-create": ["base", "head", "title_file", "body_file"], "pr-view": ["pr", "fields"],
                "pr-ready": ["pr"], "pr-checks": ["pr"], "pr-merge": ["pr", "method", "approved_sha"],
                "pr-publish-record": ["pr", "gate_sha", "record_file"]}.get(op, [])
    if op not in ("host", "repo-identity"):
        required = ["repo", *required]
    if args.host == "azure" and op not in ("host", "repo-identity", "repo-id"):
        required.append("repo_id")      # every call names the repository by its GUID
    if args.host == "azure" and op == "pr-merge":
        required.append("base")         # the target branch is checked before completion
    if args.host == "github" and args.repo is not None and not re.fullmatch(
            r"[A-Za-z0-9][A-Za-z0-9_.-]*/(?!\.\.?$)[A-Za-z0-9_.-]+", args.repo):
        ap.error("--repo must be owner/name on GitHub")
    if args.repo_id is not None and not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", args.repo_id):
        ap.error("--repo-id must be a repository GUID")
    if args.operation == "repo-id" and args.host != "azure":
        ap.error("repo-id is for Azure DevOps")
    missing = [n for n in required if getattr(args, n) is None]
    if missing:
        ap.error(f"{args.operation} needs --{', --'.join(m.replace('_', '-') for m in missing)}")
    return args


def main(argv: list[str]) -> int:
    utf8_stdio()
    args = parse(argv)
    try:
        op = args.operation
        # These two read origin, so they need no --repo.
        if op == "host":
            print(host_of(origin_url()))
            return 0
        if op == "repo-identity":
            print(github_identity() if args.host == "github" else azure_identity(origin_url()))
            return 0
        if args.host == "github":
            host = GitHub(args.repo)
        else:
            host = AzureDevOps(args.repo, args.repo_id, args.settle_seconds)
        if op == "repo-id":
            print(host.repo_id_of())
        elif op == "default-branch":
            print(host.default_branch())
        elif op == "merge-methods":
            print(" ".join(host.merge_methods()))
        elif op == "pr-create":
            print(host.pr_create(args.base, args.head, read_record(args.title_file, "the title file"),
                                 read_record(args.body_file, "the body file")))
        elif op == "pr-view":
            print("\t".join(host.pr_view(args.pr, args.fields.split(","))))
        elif op == "pr-ready":
            host.pr_ready(args.pr)
        elif op == "pr-checks":
            if args.host == "github":
                host.pr_checks(args.pr, args.wait_seconds)
            else:
                host.pr_checks(args.pr, args.wait_seconds, args.poll_seconds or 30)
        elif op == "pr-merge":
            if args.method not in METHODS:
                raise Refused(f"unknown merge method: {args.method}")
            if args.host == "github":
                print("\t".join(host.pr_merge(args.pr, args.method, args.approved_sha, args.base)))
            else:
                print("\t".join(host.pr_merge(args.pr, args.method, args.approved_sha, args.base,
                                               args.poll_seconds or 5)))
        elif op == "pr-publish-record":
            host.pr_publish_record(args.pr, args.gate_sha, read_record(args.record_file))
    except (Refused, KeyError, TypeError) as exc:
        print(f"repo_manager: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))

# Known Issues

Open defects, most severe first. [ROADMAP.md](ROADMAP.md) carries the one-line index; this
file carries enough detail to pick an item up without digging.

Each entry has a stable ID — use it in branch names (`bugfix/ki-02-<slug>`) and in the
CHANGELOG entry that closes it. How an entry enters and closes is in [ROADMAP.md](ROADMAP.md).

The `project-docs` roadmap check reads these levels, Severity, Likelihood, Path and Area below, in row order,
from the template bundled with `project-docs`. In a project's own copy the tables are for
reading: editing them changes nothing. Severity and Likelihood are required, and ROADMAP mirrors
them. Path and Area are optional for now; check validates them when present, and ROADMAP does not
mirror them.

**Steps To Reproduce** say how to make the defect happen, from a clean start. **Example
Scenario** says why it matters, in the project's own terms.

## Severity

| Level | Means |
| ------- | ------- |
| **Critical** | Loses or corrupts data, or sends wrong information to real recipients. |
| **High** | Silently produces a wrong result, or reports success without doing the work. |
| **Medium** | Wrong under conditions the operator can notice or work around. |
| **Low** | Cosmetic, or wrong in a field nothing consumes. |

**Severity is the consequence if it fires, and nothing about how often.**

## Likelihood

| Level | Means |
| ------- | ------- |
| **Almost Always** | Anyone following the documented workflow hits it. |
| **Likely** | Hit whenever a common condition holds — a second machine, an overlapping run, a particular option. |
| **Rare** | Needs an unusual trigger, or only bites in combination with another failure. |

**Judge the harm, not the code path.** A wrong value computed on every run is `Rare` when it only
misleads after something else has already failed, and **a defect that is always present but
harmful only in combination is `Rare`**. Conversely, if a documented step is what triggers it,
that is `Almost Always` for everyone who follows the step, however unusual it looks from outside.

**Rate both, because one number cannot carry both.** `Rare · Critical` and `Almost Always · Low`
are opposite kinds of work — the first is a landmine, the second is friction — and a single
rating hides which you are looking at. Both still get fixed.

## Path

| Level | Means |
| ------- | ------- |
| **Happy Path** | The documented workflow, run normally, with ordinary inputs. |
| **Unusual Input** | Odd but legal data: strange names, exotic formats, a rarely used option. |
| **External Interference** | Another process or user writing the same files, a crash or kill mid-run, a hostile local writer, a filesystem quirk. |

## Area

| Level | Means |
| ------- | ------- |
| **Code** | The defect is in code that runs. |
| **Docs** | The defect is in prose: a skill, a README, a comment. |
| **Tests** | The defect is in a test or its fixture. |

**Path is what kind of use reaches the defect; Area is what kind of file holds it.** A README step
that breaks the workflow is `Docs` on the `Happy Path`.

**A grouped entry** holds deferred findings that do not get an entry of their own (see
`external-review`, "Filing deferred known issues") and that share one unit and one kind of
defect. Its title names both (`Edge cases in install-link.sh`). It is rated by its most severe
member, and its **Where** cites the unit. Each section lists the members, one bullet or step
each, and each member keeps its own Source. When a member is fixed, remove it from the list;
close the entry when none is left.

---

<a id="ki-148"></a>

## KI-148 — Edge cases in phase-workflow's git and evidence helpers

**Severity:** Critical
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [publish-release.sh](../skills/phase-workflow/publish-release.sh) — `for protected in main master; do`

### What Happens

A grouped entry: `publish-release.sh`, `mutation-restore.sh`, `verify_assertions.sh`,
`phase-record.py` and the fences that call them.

- A release retry checks the approved head but can tag a merge into the wrong base, and tag
  confirmation and branch cleanup can diverge after a retry. Source: gpt-6.2-sol:high (sol-19,
  sol-20). This was KI-90 and KI-95.
- The local release helper protects only branches named `main` or `master`, case-sensitively,
  and takes `$TAG`, `$BRANCH` and `$APPROVED` without an option guard. Source:
  gpt-6.2-sol:high (sol-23), gemini-4-neon-high (neon-c8-2, neon-c8-3, neon-c8-5, neon-c8-7,
  neon-c8-13).
- Phase start accepts a push URL of another repository, `gh pr create` omits `-R`, configured
  tag following can publish an unapproved tag, and a first push that fails after the remote
  write has no recovery path. Source: gpt-6.2-sol:high (sol-17, sol-18, sol-21),
  gemini-4-neon-high (neon-c7-7). This was KI-138, KI-139 and KI-145.
- The red audit can delete pre-existing files or leave a mutation unrestored when a target name
  holds a glob character. Source: gpt-6.2-sol:high (sol-24, sol-25, sol-26),
  gemini-4-neon-high (neon-c8-1, neon-c8-4, neon-c8-6, neon-c8-8, neon-c8-9).
- `verify_assertions.sh` can report a false GREEN on compound or rewritten assertions, and
  `phase-record.py` misreads some table shapes. Source: gemini-4-neon-high (neon-c9-1 to
  neon-c9-4, neon-c8-10 to neon-c8-12).
- `codex-review.sh` runs that share one `--out` can publish each other's answer, and some helpers
  pass a git failure's own exit code (2, 128) where their headers promise 1.
  Source: gpt-6.2-sol:high (sol-c2-5, sol-c2-18).
- Interrupting `codex-review.sh` does not stop the reviewer it started; the clone waits for it.
  Source: gpt-6.2-sol:high (sol-p2-c1-11).
- `codex-review.sh`: `mv` can still move an answer into a folder that appears at the last
  moment. `red-check.sh` takes `new-tests/.` as a
  file and resolves a bare `--python` from the audit tree. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (pass 3).
- `codex-review.sh` clears `GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_COUNT`, global and system config
  for the clone, checkout and reviewer, but not `GIT_CONFIG` or `GIT_EXTERNAL_DIFF`; the reviewer
  test does not cover system config or `GIT_CONFIG_COUNT` alone. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (post-gate review).
- `record-reset.sh` writes to `docs/PHASE_RECORD.md.new` without checking what is there. If the
  branch has a symlink by that name, the file it points to, outside the repository, is
  overwritten. Observed on 2026-12-22 with a stand-in for a shell startup file. Write to a
  `mktemp` file and refuse a link. Source: claude-opus-5-6 (security review).

### Steps To Reproduce

1. In a fixture repository whose default branch is `trunk`, run `publish-release.sh` in its
   local mode on `trunk`.
2. It does not refuse, though it refuses the same run on `main`.

### Example Scenario

Each member needs a second failure or an unusual name first: a retry after a partial merge, a
default branch not called `main`, a file named with `[`.

### Notes For A Fix

Read the protected branch from the recorded `DEFAULT_BRANCH`, put `--` before every argument
that can start with `-`, and match targets literally (`:(literal)`).

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-151"></a>

## KI-151 — The design-review evidence and grading harness

**Severity:** High
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Code
**Where:** [evidence.py](../skills/design-review/tests/evidence.py) — `def cmd_check(`

### What Happens

A grouped entry for the design-review stage: the tools under `skills/design-review/tests/` that
record pressure-test runs and grade them, and the README that describes them.

- The Results rollup labels stale evidence `Current`, and the evidence recorder can certify both
  arms without checking the treatment. Source: gpt-6.2-sol:high (sol-37, sol-38, sol-39),
  gemini-4-neon-high (neon-c4-8, neon-c2-1, neon-c2-2).
- The grader can treat a hypothetical assertion as a fixture failure, drop guards inside `if`
  or `with`, and bind an old report to a new grade. Source: gpt-6.2-sol:high (sol-40, sol-41,
  sol-42), gemini-4-neon-high (neon-c3-1 to neon-c3-7, neon-c3-10 to neon-c3-14).
- `evidence.py`, `grade.py`, `rollup.py` and `write_results.py` misparse some input and write
  non-atomically; `rollup.py` fails under `python3 -I`. Source: gpt-6.2-sol:high (sol-43,
  sol-44), gemini-4-neon-high (neon-c2-3 to neon-c2-13, neon-c3-8, neon-c3-9, neon-c4-1 to
  neon-c4-7, neon-c4-9).
- The README contradicts its own rollup, and its blinding protocol leaks; SKILL.md assumes an
  undeclared `writing-plans` dependency and overstates what reviewers never see. Source:
  gemini-4-neon-high (neon-c1-3, neon-c1-4, neon-c1-5, neon-c1-9, neon-c1-10, neon-c1-12).
- Tests that pass with their behaviour reverted. Source: gemini-4-neon-high (neon-c2-14,
  neon-c3-15, neon-c3-16, neon-c4-10).
- Carried in from the old roadmap: KI-36 to KI-39, KI-41, KI-44, KI-47 to KI-51, and ENH-14,
  ENH-16, ENH-18, ENH-22, ENH-23, ENH-26, ENH-38, ENH-44.

### Steps To Reproduce

1. Run `python3 -I skills/design-review/tests/rollup.py`.
2. It fails to import its sibling module.

### Example Scenario

A new pressure-test round records its runs, and the rollup shows a rule as `Current` on evidence
an earlier round superseded.

### Notes For A Fix

Owned by the design-review stage, which follows this reset: rework the harness as one design,
not member by member.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-175"></a>

## KI-175 — Codex reviews with the user's configuration and the repository's credentials

**Severity:** High
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Code
**Where:** [codex-loop.sh](../skills/external-review/codex-loop.sh) — `-C "$(native "$ROOT")"`

### What Happens

The two reviewers do not get the same isolation:

- `codex exec` loads the user's `~/.codex` configuration, so the MCP servers it names start
  inside the review, and it reads the exported repository's own `AGENTS.md` as instructions,
  though that file is part of the material under review.
- `capture.sh` withholds credential-shaped files from the Gemini bundle, but the Codex export
  carries every tracked file not passed to `--exclude`, so Codex is kept from a committed
  `.env` only by the rubric's do-not-read instruction.

From reading the code, phase-workflow's `codex-review.sh` also loads the user's configuration and
the repository's `AGENTS.md`, since it runs `codex review` in a plain clone.

This holds on every OS; it was found during the Windows plan review and left out of that
phase's scope.

### Steps To Reproduce

1. Commit a file named `.env` holding `TOKEN=canary` to a test repository, and add an MCP
   server to `~/.codex/config.toml`.
2. Run a `repo` review there.
3. The Codex export holds `.env`, and the Codex session lists the MCP server; neither should
   reach the reviewer.

### Example Scenario

A repository with a committed secret, or an `AGENTS.md` written to steer an agent, is reviewed
by a session that can read the one and obeys the other.

### Notes For A Fix

Run Codex with an isolated configuration (no MCP servers, no project instruction files) and
leave credential-shaped files out of the export with the same screen `capture.sh` applies.

**Source:** gpt-6.2-sol:high — plan review, external-review on Windows 2026-12-01 (F-05).

---

<a id="ki-153"></a>

## KI-153 — The repro sandbox grants more than its guarantees say

**Severity:** High
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [repro-sandbox.sh](../skills/external-review/repro-sandbox.sh) — `(subpath "/Library") (subpath "/opt/homebrew")`

### What Happens

A grouped entry.

- The macOS profile lets reviewer steps read `/Library`, `/opt/homebrew` and `/private/etc`,
  and the fixture restores source and history outside the review's selection. Source:
  gpt-6.2-sol:high (sol-14, sol-15), gemini-4-neon-high (neon-c6-4). This was KI-137.
- `xcrun`-shimmed tools break, the Docker fallback uses an unpinned image missing `bash` and
  `git`, and only `/` is refused as `FIXTURE`. Source: gemini-4-neon-high (neon-c6-5,
  neon-c6-6, neon-c6-7). This was KI-140 and KI-144.
- Its tests use mocks that miss host-filesystem access. Source: gemini-4-neon-high
  (neon-c7-13, neon-c7-14).

### Steps To Reproduce

1. Run `repro-sandbox.sh "$(mktemp -d)" -- /bin/cat /Library/Preferences/.GlobalPreferences.plist`.
2. The read succeeds.

### Example Scenario

Reviewer steps are evidence, not commands, and are read first; the sandbox is the second line.
A step that reads host configuration would get further than SKILL.md suggests.

### Notes For A Fix

Narrow the read list to what the tools need, refuse `$HOME` and any git work tree as
`FIXTURE`, and pin the Docker image.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-154"></a>

## KI-154 — The dependency scan can report coverage it does not have

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [dependency-scan.py](../skills/phase-workflow/dependency-scan.py) — `def declares_dependencies(`

### What Happens

A grouped entry: `dependency-scan.py`.

- An unrelated lockfile can count as coverage, and invalid or conditional requirement lines
  read as verified pins. Source: gpt-6.2-sol:high (sol-28, sol-29), gemini-4-neon-high
  (neon-c7-6).
- A scanner error can stop the scan before any report, `osv-scanner.toml` is parsed by regex,
  and case-insensitive paths can collide on macOS. Source: gpt-6.2-sol:high (sol-30),
  gemini-4-neon-high (neon-c7-5, neon-c7-9, neon-c7-10).
- This was KI-77, KI-81, KI-84, KI-87, KI-92, KI-93 and KI-94, found again by class.

### Steps To Reproduce

1. In a fixture, add `requirements.txt` with `requests>=2 ; python_version<"3.8"`.
2. Run the scan: the line reads as a pinned, verified requirement.

### Example Scenario

These repositories have no lockfiles today, so the scan reports gaps, not false coverage. A
repository with a Python lockfile in a subfolder would see it.

### Notes For A Fix

Tie each lockfile to the manifest beside it, and parse requirements with `packaging` rules or
report them as gaps.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-155"></a>

## KI-155 — The roadmap check and the name check misparse some Markdown

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [name_check.py](../skills/project-docs/name_check.py) — `def check_command(`

### What Happens

A grouped entry: `roadmap.py` and `name_check.py`.

- `roadmap.py check` can accept an index row in the wrong section, a remote-only citation, or a
  title with an escaped pipe misread; `init` can report success on an unusable path. Source:
  gpt-6.2-sol:high (sol-31, sol-33, sol-34), gemini-4-neon-high (neon-c10-3, neon-c10-10 to
  neon-c10-17). This was KI-78, KI-79, KI-85, KI-88, KI-91, KI-102 and KI-109.
- The name check misses interpreter options such as `-I`, lone flags, deleted folders and some
  encoded names, and HTML comments or blockquotes can hide text from it. Source:
  gpt-6.2-sol:high (sol-35, sol-36), gemini-4-neon-high (neon-c10-1, neon-c10-2, neon-c10-4 to
  neon-c10-9, neon-c10-18). This was KI-82 and KI-83.
- The name check misses option forms such as `bash -euo pipefail x.sh`, `bash -O extglob x.sh` and
  `python3 -c'pass'`, stdin modes and Node's long forms. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (pass 3).

### Steps To Reproduce

1. In a fixture repository, write a doc line `python3 -I scripts/gone.py` in backticks.
2. Run the name check: it reports nothing, though `scripts/gone.py` does not exist.

### Example Scenario

A renamed helper stays named in a doc, and the check that exists to catch it is silent.

### Notes For A Fix

Skip interpreter options before reading the script name, and parse Markdown once, shared by both
helpers (KI-160).

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-165"></a>

## KI-165 — The gate marks the PR ready before its review record is published

**Severity:** High
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [gate.sh](../skills/phase-workflow/gate.sh) — `rmgr pr-ready`

### What Happens

§3 step 7 runs `gate.sh`, which marks the PR ready for review, and only then
`publish-record.sh`, which replaces the body with the review record. If publishing fails, the
PR is ready with its draft body and no record or smoke results.

### Steps To Reproduce

1. In a fixture with a draft PR at the inspected head, run `gate.sh` as §3 step 7 says.
2. Make `publish-record.sh` fail, for example with an unreadable `--record-file`.
3. The PR is ready for review with the draft body; it should still be a draft.

### Example Scenario

A network error between the two commands leaves a reviewer notified of a PR whose evidence
is not on it.

### Notes For A Fix

Publish and verify the record while the PR is a draft, then mark it ready as the gate's last
change at the inspected head. Source: gpt-6.2-sol:high (sol-c2-2).

**Source:** gpt-6.2-sol:high — phase review, pre-setup 2026-11-30.

---

<a id="ki-168"></a>

## KI-168 — Edge cases in the smoke matrix

**Severity:** High
**Likelihood:** Rare
**Path:** External Interference
**Area:** Tests
**Where:** [smoke-matrix.sh](../tests/smoke-matrix.sh) — `session_rc=0`

### What Happens

A grouped entry for `tests/smoke-matrix.sh`.

- The session runs the candidate's helpers with the operator's own access: nothing but the
  prompt keeps it in the fixture. Source: gpt-6.2-sol:high (sol-c3-2).
- The exit codes are the session's own report; the script cannot tell that the named commands
  ran. Source: gpt-6.2-sol:high (sol-c3-6).
- The branch check accepts a ref ending in `refs/heads/<branch>`; the Codex route installs a
  branch that can move after the check; the result reader reads 16 bytes and can follow a
  replaced file. Source:
  gpt-6.2-sol:high, gemini-4-neon-high (pass 3).
- The Claude Code snapshot comes from `git archive`, so tracked symlinks and `export-ignore` or
  `export-subst` attributes carry into it; the session's Bash can still write outside it; no
  smoke check notices if the snapshot is dropped. Source: gpt-6.2-sol:high, gemini-4-neon-high
  (post-gate review).
- The Claude Code snapshot is writable, so a session can change a helper and pass with the
  edited copy; a failed cleanup of the work folder is not reported. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (review of the snapshot change).
- The agy canary counts as refused when the file is absent, though a session that skipped the
  write leaves it absent too; `same_rc` reads a result file `check_rc` already refused.
  Source: gpt-6.2-sol:high (sol-16, sol-17).

### Steps To Reproduce

1. Give the session a stub that writes `0` to each `.rc` file without running anything.
2. The matrix reports every check ok.

### Example Scenario

A candidate branch with a helper that reads outside the fixture is not stopped by the smoke
run, only by review of the branch.

### Notes For A Fix

Run the session under a separate account or a filesystem sandbox, and have the script run the
named commands itself where it can, as drawio's matrix now validates the `.drawio` it is given.

**Source:** gpt-6.2-sol:high — phase review, pre-setup 2026-11-30.

---

<a id="ki-170"></a>

## KI-170 — The origin URL repo_manager.py reads can differ from the one git uses

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [repo_manager.py](../skills/phase-workflow/repo_manager.py) — `def origin_url(`

### What Happens

`origin_url()` reads `remote.origin.url` as configured: before any `url.<base>.insteadOf`
rewrite, and the last value when there are several. git, `discover-repo.sh` and
`publish-release.sh --check-origin` use `git remote get-url origin`: after the rewrite, and the
first value. A repository that uses an `insteadOf` alias fails `host`, and one with two fetch
URLs can have its identity read from a repository other than the one git contacts.

### Steps To Reproduce

1. In a fixture, set `origin` to `gh:owner/name` and `url.https://github.com/.insteadOf` to `gh:`.
2. Run `discover-repo.sh`.
3. The origin check passes and `host` refuses the URL; both should read the same URL.

### Example Scenario

A user with an `insteadOf` alias cannot start a phase, or, with two fetch URLs, the gate
confirms a repository identity git never fetched from.

### Notes For A Fix

Read the effective URL (`git remote get-url origin`) and refuse when the raw and effective forms
name different repositories, or more than one fetch URL. The tests resolve the Azure DevOps
fixture through `insteadOf`, so they need another way to reach the bare repository offline.

**Source:** gpt-6.2-sol:high and gemini-4-neon-high — phase review, Azure DevOps support 2026-12-01.

---

<a id="ki-171"></a>

## KI-171 — Windows edge cases in the phase-workflow and project-docs helpers

**Severity:** High
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [roadmap.py](../skills/project-docs/roadmap.py) — `def signals_held(`

### What Happens

Windows cases still open:

- A Ctrl+C between a file change and its recording leaves `roadmap.py` unable to roll it back,
  since Windows has no signal mask (`signals_held`).
- An NTFS junction is not a symlink to `Path.is_symlink()`, so `name_check.py` and
  `roadmap.py` can read or write through one.
- On Windows, `os.mkdir(path, 0o700)` before Python 3.9.20, 3.10.15, 3.11.10 and 3.12.4
  ignores its mode, so `repo_manager.py`'s request folder inherits the temporary folder's
  ACL; later versions restrict it.
- `repo_manager.py` decodes `az` output as UTF-8; an `az` install that writes a legacy code
  page can alter a project name, and `dependency-scan.py`'s export can mis-place a tree entry
  whose name holds a backslash or drive letter.

### Steps To Reproduce

1. On Windows, make `docs` an NTFS junction to a sibling folder.
2. Run `roadmap.py init`.
3. It writes through the junction; it should refuse it.

### Example Scenario

A repository with a junction under `docs`, or a shared temporary folder on a multi-user
Windows server, gets less protection there than on macOS or Linux.

### Notes For A Fix

Treat name-surrogate reparse points as links, defer a Windows interrupt until the change is
recorded, lock request files with `icacls` as `scratchpad.py` does for the review scratchpad,
and refuse undecodable `az` output instead of replacing it.

**Source:** gpt-6.2-sol:high and gemini-4-neon-high — phase review, Azure DevOps support 2026-12-01.

---

<a id="ki-173"></a>

## KI-173 — Edge cases in repo_manager.py's merge loop, checks and diagnostics

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [repo_manager.py](../skills/phase-workflow/repo_manager.py) — `def outcome(`

### What Happens

Found by the third review pass, after the loop's stop rule:

- The diagnostic redactor strips URL queries only for a lower-case `http` or `https` scheme,
  and keeps any user and password in a URL it shortens.
- A merge whose reads stay stale past the settle time ends `OPEN none 0`: an exit field of 0
  for a PR that is neither merged nor completing.
- `--poll-seconds` accepts negative and non-finite values (a traceback), treats `0` as the
  default, and the merge loop sleeps the full interval past its deadline.
- During phase-start discovery, `merge_methods()` reads an effective-policy reply with no
  `value` as no policies. During checks, `policy_state()` refuses a reply that is not a list,
  but a list holding `null` raises and a row without a configuration is skipped.
- A queued build whose policy sets `manualQueueOnly` is waited on, though it needs a person.
- A record thread reopened between the thread list and the comment update has its first
  comment overwritten (Path: External Interference).
- An Azure DevOps organisation segment is checked only as a command token, so `..` reaches the
  `--org` URL's path.
- Tests: no case for a Build or Status known only by type id, a running policy of another
  type, or an unknown PR status in `pr-merge`; and none runs the step scripts under bash 3.2
  or covers a successful Azure DevOps gate and cleanup, so a step script that went back to
  `${REPO_ID:+--repo-id "$REPO_ID"}` could pass CI.
- Every step script passes `--repo-id`, empty on GitHub, so `repo_manager.py` reads an empty
  value as none and cannot tell a GitHub call from an Azure DevOps call that lost its GUID
  until the Azure DevOps check refuses it. The six `rmgr()` wrappers are copies of one line,
  and the comment above five of them blames bash 3.2 alone: the one-word result comes from
  expanding the old form inside the `IFS=$'\t' read` that some of them feed.

### Steps To Reproduce

1. Make a fake `gh pr checks` fail and print `HTTPS://ci.example.invalid/run?token=x`.
2. Run `repo_manager.py pr-checks --host github --repo owner/name --pr 7`.
3. The output holds `token=x`; it should not.

### Example Scenario

A CI link carrying a short-lived token reaches a phase transcript, or a merge that never
confirmed reads as a clean exit.

### Notes For A Fix

Parse URLs case-insensitively and drop user info, queries and fragments; return exit field 1
for any outcome other than MERGED or completing; validate `--poll-seconds` and clamp sleeps;
validate every policy row and the reply envelope; read `manualQueueOnly`; publish a changed
record in a new closed thread; check the organisation name against Azure's rules.

**Source:** gpt-6.2-sol:high and gemini-4-neon-high — phase review pass 3, Azure DevOps support 2026-12-01.

---

<a id="ki-177"></a>

## KI-177 — Windows hardening gaps in external-review's scratchpad and launches

**Severity:** High
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [scratchpad.py](../skills/external-review/scratchpad.py) — `owner = re.search(r"O:` · [deadline.py](../skills/external-review/deadline.py) — `def run_windows(` · [discovery.sh](../skills/external-review/discovery.sh) — `if models="$(agy models`

### What Happens

A grouped entry: what the Windows scratchpad and process checks do not yet catch.

- The owner check never runs on Windows: `icacls /save` writes the access list without the
  owner, so `O:` is absent and a pad another account created and owns passes `ensure`.
  Source: gpt-6.2-sol:high (sol-4), gemini-4-neon-high (neon-c2-1).
- A new Windows pad is created with the parent's access and locked a moment later; the rung
  file, capture's outputs and the export destination are checked and then opened by name.
  Source: gpt-6.2-sol:high (sol-5), gemini-4-neon-high (neon-c2-7, neon-c2-9).
- The access-list parser refuses a private folder whose SACL carries flags and no entries
  (`S:AI`), as an elevated session can show; `remove` on Windows uses no `\\?\` path, so a
  long path is reported as already gone, and a read-only file blocks it; an empty `SystemRoot`
  makes `System32\icacls.exe` relative. Source: gemini-4-neon-high (neon-c2-5, neon-c2-6,
  neon-c2-8).
- `deadline.py` on Windows returns 124 before the child has gone, so the caller's `mv` can meet a
  file still held; it accepts `inf` seconds and a drive-relative name such as `C:codex.exe`.
  Source: gemini-4-neon-high (neon-c1-10, neon-c1-11).
- `discovery.sh` runs `agy models` outside `deadline.py`, so a hung listing has no bound and a
  non-native `agy` is not refused there. Source: gpt-6.2-sol:high (sol-2), gemini-4-neon-high
  (neon-c1-2).
- A Git Bash session that exports `MSYS_NO_PATHCONV=1` breaks the calls that rely on Git Bash
  converting a path for native Python. Source: gemini-4-neon-high (neon-c1-4, neon-c4-4).
- The exporter runs a bare `git`: with its working folder outside the repository, a `PATH`
  entry that names the checkout, or Python's own folder, can still supply a `git.exe`.
  Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 3).

### Steps To Reproduce

1. On Windows, as account B, create `C:\Temp\pad` and grant only account A's SID full access.
2. As account A, run `scratchpad.py ensure C:\Temp\pad`.
3. It exits 0; it should refuse a pad owned by another account, since B can rewrite the list.

### Example Scenario

On a shared Windows machine, another user pre-creates the scratchpad folder a review will use
and later grants themselves access to the bundle and the answers.

### Notes For A Fix

Read the owner and the list with `GetNamedSecurityInfoW` through `ctypes`, and create the pad
with its final descriptor (`CreateDirectoryW` with security attributes). Wait for the job's
processes to end before `deadline.py` returns, require a finite bound, and route `agy models`
through `deadline.py`.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — phase review, external-review on Windows 2026-12-05.

---

<a id="ki-178"></a>

## KI-178 — A phase review sends deleted files from credential-shaped folders to the reviewers

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [capture.sh](../skills/external-review/capture.sh) — `if [ "$?" = 1 ]; then allowed=0; fi`

### What Happens

`capture.sh` withholds a file when its name, or a folder above it, looks like a credential. For a
deleted file it checks only the file's own name. So the old content of `prod.env/settings` goes
into the bundle once the branch deletes it. The same file is withheld when it is modified. The
printed count of withheld files does not include it.

### Steps To Reproduce

Run on 2026-12-22 with made-up values:

1. On `main`, commit `prod.env/settings`, `certs.pem/server` and `prod.env/other`.
2. On a branch, delete the first two and change the third.
3. Run `capture.sh phase <scratchpad> main`.
4. Observed: `bundle.txt` holds the full text of both deleted files. Only `prod.env/other` is
   withheld.

### Example Scenario

You notice real values in a tracked `prod.env/` folder and delete it on a branch. The phase review
of that branch sends the values to a third party.

### Notes For A Fix

Run `credential_shaped` on the path in the deletion branch too, and report the file as withheld.
Correct the comment above `credential_shaped`, which says a folder excludes everything under it.
[KI-175](#ki-175) covers what the Codex export carries.

**Source:** claude-opus-5-6 — security review of the whole repo, 2026-12-22.

---

<a id="ki-166"></a>

## KI-166 — A review with one eligible reviewer still probes the other

**Severity:** Medium
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Code
**Where:** [probe.sh](../skills/external-review/probe.sh) — `PROBE_ARGS=()`

### What Happens

`probe.sh` probes every reviewer the rung file names, and refuses to run without a Codex
root whenever Codex has rungs. When the author is Codex, only Gemini is eligible, yet the probe
still needs an export and contacts Codex.

### Steps To Reproduce

1. Write a rung file with both reviewers' rungs.
2. Run `probe.sh --scratchpad <dir>` with no `--root`.
3. It exits 1 before probing Gemini; it should probe Gemini alone.

### Example Scenario

A phase run from Codex already has a Gemini-only review, since Codex is the author, yet every
probe stops until someone builds a Codex export nobody uses.

### Notes For A Fix

Give `probe.sh` a way to name the eligible reviewers, and require `--root` only when Codex is
one of them. ENH-47, which adds Claude as a reviewer, is a natural place to do it. Source:
gpt-6.2-sol:high (sol-c1-3).

**Source:** gpt-6.2-sol:high — phase review, pre-setup 2026-11-30.

---

<a id="ki-167"></a>

## KI-167 — The documented-call tests skip Python helpers and stop at --help

**Severity:** Medium
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Tests
**Where:** [test_skill_text.py](../tests/test_skill_text.py) — `INVOCATION = re.compile(`

### What Happens

`SkillDirTest` matches only `"${SKILL_DIR}/x.sh"` calls, so the `python3 -I` calls to
`roadmap.py`, `name_check.py`, `phase-record.py` and `dependency-scan.py` are never checked for
existence or flags. The relocated-copy test runs `--help` on most scripts, which exits before any
sibling is called. The required-flag check also counts a flag named in a trailing comment or
another argument's value, and the name-check option tests do not assert that a Python or Node
script is found. Source: gpt-6.2-sol:high (sol-p2-c1-14, sol-p2-c2-10).

### Steps To Reproduce

1. In `skills/project-docs/SKILL.md`, pass `--no-such-option` to the documented `name_check.py`
   call.
2. Run `python3 -m unittest tests.test_skill_text`. It passes; it should fail.

### Example Scenario

A renamed Python flag in a SKILL.md call reaches the user as an argparse error mid-phase.

### Notes For A Fix

Match `.py` calls too and check their flags against each module's `add_argument` calls; run one
real step, not only `--help`, of each sibling-calling helper from the relocated copy.
Source: gpt-6.2-sol:high (sol-c3-11, sol-c3-12), gemini-4-neon-high (neon-c3-7).

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — phase review, pre-setup 2026-11-30.

---

<a id="ki-172"></a>

## KI-172 — Edge cases in repo_manager.py's Azure DevOps side

**Severity:** Medium
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [repo_manager.py](../skills/phase-workflow/repo_manager.py) — `MARKER = "<!-- phase-workflow review record -->"`

### What Happens

- The record thread is found by its marker, whoever wrote the comment.
- Some valid forms are refused or changed: `git+ssh` GitHub URLs, the short
  `_git/<project>` Azure DevOps form, `ssh://...@vs-ssh.visualstudio.com/v3/...`, upper-case
  hosts in the scp form, a repository whose name ends in `.git`, and a branch name with `+`.
- The step scripts split tab-separated fields with `IFS=$'\t' read`, which merges two tabs, so
  an empty field in the middle shifts the rest.
- The project list stops at a page shorter than the page size and follows no continuation
  token. The effective merge-policy list is read in one request and ignores the
  `continuation_token` `az devops invoke` returns, so even a short or empty first page can hide
  the rest. The PR policy evaluations are read in one request too; whether the service
  truncates that list is unverified.
- `pr-view` maps a completed PR with no merge commit yet to `MERGED`; `release-tag.sh` then
  stops without tagging, and resuming at §4 step 5 repeats until the commit appears.

### Steps To Reproduce

1. Run `IFS=$'\t' read -r a b c <<< $'OPEN\t\tnone'`.
2. `b` holds `none`; it should be empty.

### Example Scenario

A PR whose head comes back empty is read by `merge.sh` with its fields shifted, or a phase on
a repository with an unusual name stops at discovery.

### Notes For A Fix

Print one field per line or use a non-whitespace separator; check the record comment's
author; widen the URL forms with tests for each.

**Source:** gpt-6.2-sol:high and gemini-4-neon-high — phase review, Azure DevOps support 2026-12-01.

---

<a id="ki-160"></a>

## KI-160 — Fences and Markdown structure are parsed in several places

**Severity:** Medium
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [fence.py](../tests/fence.py) — `def fence(`

### What Happens

`tests/fence.py`, `test_skill_text.py`'s `section()`, `roadmap.py` and `name_check.py` each parse
fences or headings their own way, and they already disagree on nested fences and `#` inside a
fence. Source: gpt-6.2-sol:high (sol-45), gemini-4-neon-high (neon-c11-2, neon-c12-3).

### Steps To Reproduce

1. Put a four-backtick example holding a three-backtick fence in a SKILL.md.
2. `fence()` reads the inner fence as the end of the outer one.

### Example Scenario

A new skill example breaks a text test for a reason unrelated to its content.

### Notes For A Fix

One small parser, imported by the rest; this repository already has three callers.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-176"></a>

## KI-176 — Edge cases in external-review's export, capture and review loops

**Severity:** Medium
**Likelihood:** Rare
**Path:** External Interference
**Area:** Code
**Where:** [codex_root_export.py](../skills/external-review/codex_root_export.py) — `def check_stored(` · [capture.sh](../skills/external-review/capture.sh) — `perl -e 'exit(-B $ARGV[0] ? 0 : 1)'`

### What Happens

- `capture.sh` withholds an empty file as binary, because Perl's `-B` is true for an empty
  file. It fails closed: the file is counted as withheld, never sent.
- `capture.sh` accepts a file whose named diff driver is set `binary`, which still reaches the
  bundle as `Binary files differ`, and reads a failed `git check-attr` as no attribute.
  Source: gpt-6.2-sol:high (sol-7), gemini-4-neon-high (neon-c1-12).
- The export does not check the blob size `git cat-file` declares or git's exit status, so an
  interrupted read can leave a short file. Source: gpt-6.2-sol:high (sol-10),
  gemini-4-neon-high (neon-c1-9).
- `codex-root.sh` calls `cygpath -u` for a destination shaped like `a:/out` without checking it
  exists, which fails on POSIX. Source: gemini-4-neon-high (neon-c1-14).
- The loops' output check accepts a numbered line anywhere in the answer, a fenced example
  included; a Gemini run that exits 0 with no stream is recorded failed, not cut off, when
  stderr says it timed out; `progress.sh` flags a run past 25 minutes whatever its bound.
  Source: gpt-6.2-sol:high (sol-11, sol-14), gemini-4-neon-high (neon-c1-6).
- From pass 2: the output check also accepts `1.***` with no finding text, and refuses
  `__1.__`; a folder whose resolved path ends in a newline still loses it in `$(pwd -P)`, in
  capture and in the loops' scratchpad path, and a relative scratchpad under `CDPATH` gives two
  lines. Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 2).
- Also from pass 2: `gemini-loop.sh` and `preflight.sh` do not refuse a scratchpad inside the
  repository, where agy's workspace discovery would still find the repository's rules
  (`capture.sh` does refuse one); `deadline.py` passes on a child's own exit status 124, which
  the Codex loop reads as its deadline. Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 2).
- From pass 3: a run that exits non-zero is never judged, so a stream where a tool ran can still
  be deleted after a confirmed downshift; the probe gate matches the verdict's text, which a
  tool name could carry; an ERROR result with no `response`, or a stream with no result, skips
  the probe; a `step_update` event with no payload passes. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (pass 3).
- From passes 4 and 5, after the export checks names in the destination: on Python 3.9 the
  check's `os.walk` recurses, so a tree about 1,000 folders deep raises `RecursionError` after
  writing, which `main()` does not catch, and the export is left; an interrupt, or a Windows
  handle that blocks deletion, also leaves a written export, though SKILL.md says a refusal
  leaves nothing; an omitted symlink `Guide` beside `guide/b.md` opens that folder on a
  case-folding disk; a file beside a folder of the same folded name is refused with the raw
  `OSError` text, not a named reason; C1 controls such as U+0085 pass the control-character
  check; the module docstring renders the `\\?\\` prefix as `\?\`. SKILL.md's probe gate omits
  the deadline and the stderr match and the ERROR-without-`response` case above, and its
  failure-probe classes omit `MISSING` and a blank `FAILED` excerpt. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (passes 4 and 5).
- From /code-review high, after the `--remove` and `--exclude` fixes: the export marker is a
  file name only, so any folder holding a file named `.codex-root-export`, an export of a
  repository that tracks that name included, counts as an export; `capture.sh` matches
  `--exclude` as a glob and `codex-root.sh` literally, so one scope list can pass one script
  and fail the other.
- From pass 6, on the `--remove` and `--exclude` fixes. Each path below reaches only a folder
  that holds the marker or is empty, so the most it removes is an export: on Windows a `\\?\`
  operand with a trailing separator, or a drive-relative `C:..`, passes the link and `..`
  checks; a linked
  parent can reach another review's export; the empty-folder branch checks, then calls
  `rmtree`, so a file added in between goes too, and an empty folder that is not an export is
  removed, through a linked parent too; the marker is opened without `O_EXCL`, so a link
  planted at that name is written through; a tracked `.codex-root-export/` folder, a tracked
  `.CODEX-ROOT-EXPORT` on a case-folding disk, or an excluded root file of that name breaks
  the export; `--remove ""` called on the Python helper directly names the working folder; on
  POSIX the `..` check splits on `\`, refusing a literal `\..\` in a name; the read-only
  handler raises a new `OSError` and drops the original; a OneDrive, Cloud Files or ProjFS
  folder carries a reparse point and is refused as a link, and the comments say `islink()`
  misses junctions only before 3.12 (it still does; 3.12 added `isjunction()`). In phase mode
  a staged-only path satisfies an exclusion though capture reads neither the index nor it; a
  refused exclusion has already truncated a reused scratchpad's bundle. Source:
  gpt-6.2-sol:high, gemini-4-neon-high (pass 6).
- From pass 7, on the wrapper check before `cygpath`: it maps `\` to `/` on every OS, so on
  POSIX `export\` (a literal backslash) is trimmed to `export`, and a name holding `\..\` or
  ending in `\.` is refused; it trims a drive root `C:/` or `C:\` to `C:`, which takes the
  relative branch; drive-relative `C:.` and `C:./` pass its `.` check; an MSYS system-file
  symlink is followed by `cygpath` even as the last component. Each again reaches only a
  marked folder, or nothing. Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 7).
- Severity is Medium: what is left fails closed, needs unusual input, or at worst removes an
  export. The worst otherwise is a scratchpad inside the repository, where agy reads the
  repository's rules. gpt-6.2-sol:high rated the remaining `--remove` paths High; kept at Medium
  because the marker bounds them to an export.

### Steps To Reproduce

1. Commit an empty file, `pkg/__init__.py`.
2. Run `capture.sh repo "<scratchpad>"`.
3. The file is counted as withheld, binary; it should reach the bundle as an empty text file.

### Example Scenario

A Python repository's empty `__init__.py` files are all reported withheld, and the coverage
line counts them as material the reviewers never saw.

### Notes For A Fix

Treat an empty file as text, then take the other items one at a time; most fail closed.

**Source:** /code-review high, and the real review run — phase review, external-review on Windows 2026-12-05.

---

<a id="ki-179"></a>

## KI-179 — A crafted line can hang the roadmap, name and dependency checks

**Severity:** Medium
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [roadmap.py](../skills/project-docs/roadmap.py) — `WHERE_AT = re.compile(`

### What Happens

Some regular expressions take far too long on an odd line. Nothing is read or changed; the check just
never ends.

- `roadmap.py`: `WHERE_AT` doubles its time with each repeat of `**a:**·` on a line. GitHub's code
  scanning alert for this file (`py/redos`) is correct.
- `name_check.py`: `HEADING` and `IGNORE` slow down sharply on a line with thousands of spaces.
- `dependency-scan.py`: the `pyproject.toml` patterns do the same on a very long run of blank lines.

### Steps To Reproduce

Run on 2026-12-22 with Python 3.15:

1. Time `WHERE_AT` on a line of 24 repeats of `**a:**·`. Observed: 0.9 seconds, and four times as
   long for every two more.
2. Run `roadmap.py check` on an entry with a 280-character line of the same shape. Observed: still
   running after 30 seconds.
3. Time `HEADING` on 4,000 spaces, and the `pyproject.toml` patterns on 100,000 blank lines.
   Observed: over 5 seconds each.

### Example Scenario

You run the check in a repository someone else wrote, and the phase stops there with no message.

### Notes For A Fix

Rewrite `WHERE_AT` so that no text can match in two ways, for example by splitting the line on `·`
first. Read the others the same way. Test each with a long line and a time limit. The code
scanning alert closes itself when the pattern is gone.

**Source:** claude-opus-5-6 — security review of the whole repo, 2026-12-22.

---

<a id="ki-161"></a>

## KI-161 — Doc drift in ARCHITECTURE.md and phase-workflow

**Severity:** Low
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Docs
**Where:** [ARCHITECTURE.md](ARCHITECTURE.md)

### What Happens

A grouped entry.

- ARCHITECTURE.md's External tools omit the Codex read-isolation caveat and `osv-scanner`, its
  module table breaks design-review's Direction rule, and its diagram has two crossings and
  unused machinery. Source: gpt-6.2-sol:high (sol-46), gemini-4-neon-high (neon-c1-1,
  neon-c1-2, neon-c1-6, neon-c1-7, neon-c1-8, neon-c1-11).
- phase-workflow teaches standard tool commands where it should state policy, and
  external-review documents a dirty-tree fallback `codex-root.sh` makes impossible and a
  do-not-read list shorter than `capture.sh`'s. Source: gpt-6.2-sol:high (sol-47),
  gemini-4-neon-high (neon-c7-12, neon-c5-5, neon-c5-8).
- The quoting rule's "write any `'` inside it as `'\''`" reads as applying in double quotes too,
  where it breaks the path; §3 step 3's "pass its absolute path as `--python`" can be read as the
  environment's folder, not its interpreter. Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 4).

### Steps To Reproduce

1. Compare ARCHITECTURE.md's "External tools" with README's tools table: `osv-scanner` is only
   in the README.

### Example Scenario

A reader learns the system from ARCHITECTURE.md and misses a required tool.

### Notes For A Fix

Fix in the next phase's documentation pass, which reads these files in full.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-162"></a>

## KI-162 — Gaps in this repository's test suites

**Severity:** Low
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Tests
**Where:** [capture.bats](../skills/external-review/tests/capture.bats) — `repo: a filename containing a newline is counted once`

### What Happens

A grouped entry: tests that pass with the behaviour they name removed, and suites that miss
production boundaries.

- external-review: dead canaries and constant assertions in `capture.bats`, `codex-ladder.bats`,
  `codex-root.bats` and `preflight.bats`. Source: gemini-4-neon-high (neon-c6-8 to neon-c6-15).
- phase-workflow: vacuous `dependency-scan.bats` and `bats-assertions.bats` cases, a broken
  restore test and tautological `grep -qv` checks. Source: gemini-4-neon-high (neon-c8-14 to
  neon-c8-18, neon-c9-6 to neon-c9-9).
- project-docs and the repository tests: brittle line numbers, leftover debug, bare status
  checks, and verbatim prose locks. Source: gemini-4-neon-high (neon-c10-19, neon-c11-1,
  neon-c11-3 to neon-c11-11, neon-c12-1, neon-c12-2, neon-c12-4 to neon-c12-11).
- Named regression tests that pass with their check removed, and stubs that cannot represent
  production boundaries. Source: gpt-6.2-sol:high (sol-49, sol-50). This was KI-141 and KI-147.
- `phase-git.bats` writes fixture paths into generated shell source, so a temporary path with a
  space or a `$` breaks the fixture rather than the code. Source: gpt-6.2-sol:high (sol-c3-13).
- The new review-loop and codex-review fixtures also write paths into generated shell stubs.
  Source: gpt-6.2-sol:high (sol-p2-c2-5).
- Pass 2's tests do not reach `--` in the name check, the Codex cleanup's new position, or the
  `codex-review.sh` and `red-check.sh` fixes of that pass; the rung test dropped its message
  assertions. Source: gpt-6.2-sol:high, gemini-4-neon-high (pass 3).
- From the 2.8.0 review: the Windows UNK-07 test queries the live OSV service; the scratchpad
  tests read English `icacls` output and assume a permissive umask; `scratchpad.bats` and
  `codex-ladder.bats` fake `agy` with a bash script a Windows host with `agy.exe` would bypass;
  `deadline.bats` covers one of three job-setup failures and no relative PATH entry;
  `test_scratchpad_acl.py` asserts a bare `Refused`; the FIFO, print-timeout and output-contract
  tests skip their exit status. Source: gpt-6.2-sol:high, gemini-4-neon-high (neon-c3 to neon-c6).
- From pass 2 of the 2.8.0 review: the git working-folder spy cannot show which `git.exe`
  Windows picks and never asserts it ran; `--remove` has no Windows link or junction case; the
  Gemini half of the `**1.**` test uses a form already accepted; no plan-mode newline case; no
  CRLF stream with a blank line; the Gemini failure-probe line is not run by any test.
  Source: gemini-4-neon-high (pass 2).
- `tests/agy-probe.sh` tests denial through `-p`, not the stdin route the loops use; its deny
  check greps the raw stream for the canary, which a JSON escape hides; the allow case passes
  with no result event. Source: gpt-6.2-sol:high (pass 2).
- From pass 3: no test excludes a path the phase deleted; the falsy `step_update` test covers
  two values; nothing shows a relative destination is still removed after the exporter changes
  folder; the tool-ran downshift test uses a SUCCESS result only. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (pass 3).
- From pass 5: on Linux CI the destination test takes only the both-exported branch, so it
  passes without the stored-name check; no test covers a single rewritten name (`notes.` stored
  as `notes`), a file beside a folder of the same folded name, or the escaped omitted-path line;
  `setup_capture_env` hides a failed `mktemp` under `export`, so a missing `TMPDIR` gives
  root-level fixture paths, and a `TMPDIR` ending in `/` doubles the slash. Source:
  gpt-6.2-sol:high, gemini-4-neon-high (pass 5).
- From pass 6: no test refuses a mistyped `--exclude` in phase mode or accepts one matching
  only an untracked file, so removing either branch of `check_exclusions()` passes; the phase
  acceptance test passes with the check reverted; the refusal test's `! grep` passes on a
  missing bundle; no test reaches the read-only handler's guard or plants a linked marker, and
  the old link test's target-mode check was dropped. Source: gpt-6.2-sol:high,
  gemini-4-neon-high (pass 6).
- From pass 7: the wrapper's backslash, drive-letter and doubled-separator forms are untested,
  and the link test checks the exit status, not the refusal's reason. Source:
  gemini-4-neon-high (pass 7).
- From pass 8: `require_symlinks` reads any `ln -s` failure as a missing capability, and its
  probe is a file link beside `$TEST_TMP`, not the folder link or output path the test makes;
  teardown's `rm -rf` can still meet the lock the preflight test accepts; the missing-scanner
  test keeps git's whole folder on `PATH`, which can hold a real `osv-scanner`; QC T1-3 passes
  260 characters under a temp folder deeper than about 140; CI runs Python in UTF-8 mode with
  no `claude`, so it cannot catch the manifest test's decoding reverted. Source:
  gpt-6.2-sol:high, gemini-4-neon-high (pass 8).
- From pass 9: the two CI checks read an empty `CI` as unset, so a workflow that clears it
  restores both local allowances; the preflight test compares only the leftover's name with the
  folder that held `--settings`, not its full path. Source: gpt-6.2-sol:high (pass 9).

### Steps To Reproduce

1. Make `capture.sh` count lines with `wc -l` instead of NUL-separated names.
2. Run `bats skills/external-review/tests/capture.bats`: the test named above still passes.

### Example Scenario

A regression ships with a green suite and a test whose name says it is covered.

### Notes For A Fix

Fix each test when its area is next open, with a mutation run as its red evidence.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

---

<a id="ki-163"></a>

## KI-163 — Review-record rules leave some rows ambiguous

**Severity:** Low
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Docs
**Where:** [SKILL.md](../skills/external-review/SKILL.md) — `### Disposition vocabulary — *phase / repo* mode`

### What Happens

A grouped entry: duplicates, confidence-check bugs and partly confirmed rows have no clear
disposition, and §3 and §4 disagree on how `APPROVED_SHA` is carried. Source:
gpt-6.2-sol:high (sol-48), gemini-4-neon-high (neon-c7-3). This was KI-119, KI-120, KI-121,
KI-130, KI-142 and KI-143, found again by class.

### Steps To Reproduce

1. Triage a pass where one finding duplicates a row from an earlier pass.
2. No disposition in the vocabulary fits it exactly.

### Example Scenario

Two triagers file the same duplicate two different ways.

### Notes For A Fix

Add the missing cases to the vocabulary when the review-record rules are next open.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

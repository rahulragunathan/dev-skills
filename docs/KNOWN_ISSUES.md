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

<a id="ki-174"></a>

## KI-174 — The Antigravity smoke run cannot write its results

**Severity:** High
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Tests
**Where:** [smoke-matrix.sh](../tests/smoke-matrix.sh) — `agy) agy -p "$PROMPT"`

### What Happens

Since agy 1.5.20, headless mode auto-denies `write_file` unless `permissions.allow` in agy's
`settings.json` holds a rule for it. `smoke-matrix.sh agy` passes no permission, so the
session writes none of its `smoke/*.rc` files and every check after the session's exit fails.
The plugin's steps are never reached, so the run says nothing about the branch.

### Steps To Reproduce

1. With agy 1.5.20 and no `permissions` in its `settings.json`, run
   `bash tests/smoke-matrix.sh agy --with-review`.
2. `session.log` reads "a tool required the "write_file" permission that headless mode cannot
   prompt for, so it was auto-denied".
3. Every check but the session's exit fails with "none written"; it should run the steps.

### Example Scenario

The 2.7.0 phase could not run its Antigravity smoke and landed with it recorded as a gap.

### Notes For A Fix

Grant the session write access to the fixture only, through an allow-rule scoped to the
fixture folder if agy accepts one per run, rather than `--dangerously-skip-permissions`, which
approves every tool; say in AGENTS.md what agy needs.

**Source:** smoke matrix — Azure DevOps support 2026-12-01.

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

<a id="ki-152"></a>

## KI-152 — Edge cases in capture.sh and codex-root.sh

**Severity:** High
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [capture.sh](../skills/external-review/capture.sh) — `is_binary() {`

### What Happens

A grouped entry: building what the reviewers see.

- Capture and export trust pre-existing scratch paths, and phase capture can validate one tree
  and send a patch from another. Source: gpt-6.2-sol:high (sol-3, sol-4),
  gemini-4-neon-high (neon-c5-12).
- A filename ending in a newline, an unreadable file, or a changed text file shown only as a
  binary placeholder can be counted as reviewed. Source: gpt-6.2-sol:high (sol-5, sol-6,
  sol-7), gemini-4-neon-high (neon-c5-2, neon-c5-15).
- A mistyped `--exclude` is ignored silently, `.GIT` passes the case-sensitive check, and
  `status.showUntrackedFiles=no` hides a dirty tree. Source: gemini-4-neon-high (neon-c5-4,
  neon-c5-6, neon-c5-11, neon-c5-14), with the bundles' default permissions (neon-c5-19).

### Steps To Reproduce

1. In a fixture repository, make one tracked file unreadable and run `capture.sh phase`.
2. `is_binary()` reports it as text, since perl's `-B` is false for a file it cannot read, so
   the binary check never refuses it (predicted from the code, not run).

### Example Scenario

A review pass reports full coverage on a file the reviewers never received.

### Notes For A Fix

Treat any read error as a refusal, check every `--exclude` matches something, and make scratch
paths with `mktemp`.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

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

Windows cases the 2.7.0 work left open:

- A Ctrl+C between a file change and its recording leaves `roadmap.py` unable to roll it back,
  since Windows has no signal mask (`signals_held`).
- An NTFS junction is not a symlink to `Path.is_symlink()`, so `name_check.py` and
  `roadmap.py` can read or write through one.
- `roadmap.py` checks a resolved citation path written with backslashes against a credential
  pattern that splits on `/`.
- `name_check.py`'s `through_symlink` splits a path on `/` only.
- On Windows, `TemporaryDirectory()` before Python 3.9.20, 3.10.15, 3.11.10 and 3.12.4
  ignores its 0700 mode, so `repo_manager.py`'s request file inherits the temporary folder's
  ACL; later versions restrict it.
- `find_program()` accepts a PATH entry rooted on the current drive (`\tools`) as absolute
  on Python 3.9 to 3.12, skips a quoted entry (`"C:\Program Files\GitHub CLI"`, which
  `shutil.which()` does not read either), and refuses a `.cmd` under a folder holding `&` or
  `^`, which cmd.exe reads correctly inside quotes. No test makes a planted program compete
  with the configured one.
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
recorded, compare paths in POSIX form, lock request files with `icacls` (ENH-49 adds that for
the review scratchpad), and refuse undecodable `az` output instead of replacing it. In
`find_program()`, require a drive or UNC root, strip quotes from PATH entries, narrow the
`.cmd` refusal to `%` and `!`, and test with competing programs that print different output.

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

<a id="ki-159"></a>

## KI-159 — Edge cases in the review loops, preflight and progress.sh

**Severity:** Medium
**Likelihood:** Rare
**Path:** Unusual Input
**Area:** Code
**Where:** [progress.sh](../skills/external-review/progress.sh) — `mins() {`

### What Happens

A grouped entry.

- The loops accept any non-empty answer as done, and the fallback can downshift on a diagnostic
  that is not about availability. Source: gpt-6.2-sol:high (sol-8, sol-9),
  gemini-4-neon-high (neon-c5-3, neon-c5-13). This was KI-76 and KI-89.
- `progress.sh` breaks on Linux, where `stat -f %m` succeeds with other output, and can miss an
  active Codex run or credit a stale answer. Source: gpt-6.2-sol:high (sol-11, sol-12),
  gemini-4-neon-high (neon-c6-1, neon-c6-2, neon-c6-3). This was KI-96 and KI-116.
- The no-reviewer instructions disagree, stale `.start` files survive a retry, the failure
  probe has no deadline, `deadline.py` has a signal race, and long version numbers sort wrongly.
  Source: gpt-6.2-sol:high (sol-13), gemini-4-neon-high (neon-c5-7, neon-c5-9, neon-c5-10,
  neon-c5-16, neon-c5-17, neon-c5-18).
- `gemini-loop.sh` takes an availability phrase anywhere in agy's stderr as a refusal and moves
  down a rung, without the confirming probe `codex-loop.sh` runs. Source: `/code-review high`,
  pre-setup.
- The rung readers block on a FIFO named `rungs` and accept a label rebuilt from a NUL byte; the
  rung grammar lets `m1:-x` through; `gemini-loop.sh` accepts a whitespace-only prompt; the Codex
  prompt check's `grep` takes a file named `--`. Source: gpt-6.2-sol:high, gemini-4-neon-high
  (pass 3).

### Steps To Reproduce

1. On Linux, start a review and run `progress.sh`.
2. It fails with an arithmetic error.

### Example Scenario

Reviews run on macOS today, so the Linux members wait for a machine that needs them.

### Notes For A Fix

Choose the `stat` form by testing for GNU once; treat only the reviewer's own error lines as
availability errors.

**Source:** gpt-6.2-sol:high, gemini-4-neon-high — repo review, roadmap reset 2026-11-29.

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

<a id="ki-169"></a>

## KI-169 — The design-review tests fail on Windows

**Severity:** Low
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Tests
**Where:** [test.yml](../.github/workflows/test.yml) — `design-review suites`

### What Happens

On the Windows CI runner about 30 of design-review's tests fail, so its step reports without
failing the job there. The failures were not triaged: they may be test fixtures that assume
POSIX, or real Windows bugs in its Python helpers.

### Steps To Reproduce

1. Open the CI run of any pull request.
2. Read the windows-latest job's "design-review suites" step.
3. It reports failures and passes; it should pass, or skip with reasons.

### Example Scenario

A change breaks design-review's grading on Windows and CI stays green.

### Notes For A Fix

Apply the shared Windows rules from 2.7.0 to design-review's helpers and tests, then make the
step required on Windows. KI-151 owns this harness; fix it there.

**Source:** this phase's CI runs, 2026-12-01.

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

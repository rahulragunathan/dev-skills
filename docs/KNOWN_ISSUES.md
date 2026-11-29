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

<a id="ki-149"></a>

## KI-149 — The Bats assertion gate prints 14 on this repository, where it requires 0

**Severity:** High
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Code
**Where:** [SKILL.md](../skills/phase-workflow/SKILL.md) — `--count-mid skills/*/tests/*.bats`

### What Happens

phase-workflow's Bats gate counts mid-test assertions that do not fail the test under `set -e`
rules, and the phase stops unless the count is 0. On this repository it prints 14: 11 bare
assertions in `external-review/tests/progress.bats`, and 3 in `phase-git.bats` that do fail
properly but that `bats_assertions.py` splits wrongly at a handler's semicolons. Every
phase of this repository stops at this gate.

### Steps To Reproduce

1. From this repository's root, run the gate's command:
   `python3 -I skills/phase-workflow/bats_assertions.py --count-mid skills/*/tests/*.bats`.
2. It prints 14.

### Example Scenario

The next phase here reaches step 3 of its retrospective and cannot pass the gate without
first fixing tests it did not touch.

### Notes For A Fix

Fix the parser so a `|| { …; }` handler counts as one command, then add `|| false` to the 11
real ones. Test first: a fixture with each shape, and the repository's own count pinned at 0.

**Source:** gpt-6.2-sol:high (sol-27), gemini-4-neon-high (neon-c7-2, neon-c7-8, neon-c7-15) — repo review, roadmap reset 2026-11-29.

---

<a id="ki-150"></a>

## KI-150 — Helper commands need CLAUDE_PLUGIN_ROOT, which a Codex install does not set

**Severity:** High
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Code
**Where:** [README.md](../README.md) — `reads skills as plain folders`

### What Happens

Every bundled helper is called as `$CLAUDE_PLUGIN_ROOT/skills/...`. Claude Code sets the
variable; the README's Codex install, linking each skill folder, does not. Under Codex the
commands resolve to `/skills/...` and fail. This was KI-60, found again.

### Steps To Reproduce

1. In a shell with `CLAUDE_PLUGIN_ROOT` unset, run project-docs' set-up command:
   `python3 -I "$CLAUDE_PLUGIN_ROOT/skills/project-docs/roadmap.py" init`.
2. Python cannot open `/skills/project-docs/roadmap.py`.

### Example Scenario

A phase run from Codex fails at its first helper call.

### Notes For A Fix

Belongs to the Codex setup stage, with ENH-47: resolve helpers from the installed skill's own
folder and test the plain-folder layout with the variable unset.

**Source:** gpt-6.2-sol:high (sol-16) — repo review, roadmap reset 2026-11-29; first filed by gpt-6.2-astra:max, gemini-4-argon-high, 2026-11-22.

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

<a id="ki-156"></a>

## KI-156 — The §4 prune skips the merged phase branch you are on

**Severity:** Medium
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Docs
**Where:** [SKILL.md](../skills/phase-workflow/SKILL.md) — `# fence: prune`

### What Happens

The prune step deletes local branches whose upstream is gone, except the one checked out
(`[ "refs/heads/$b" != "$CURRENT" ]`). Nothing in §4 switches off the phase branch first, so
the branch just merged is the one checked out, and it is never deleted.

### Steps To Reproduce

1. Finish a phase through §4 on its branch, as written.
2. The phase branch is still in `git branch` afterwards.

### Example Scenario

Every merged phase leaves its local branch behind, and the next phase start must step around it.

### Notes For A Fix

Before the prune, switch to the default branch and fast-forward it to `origin`. Fix with
KI-149, in one phase-workflow PR; the fence is run by `phase-git.bats`, so test first there.

**Source:** gemini-4-neon-high (neon-c7-1) — repo review, roadmap reset 2026-11-29.

---

<a id="ki-157"></a>

## KI-157 — The phase record stays "in flight" on the default branch after the merge

**Severity:** Medium
**Likelihood:** Almost Always
**Path:** Happy Path
**Area:** Docs
**Where:** [SKILL.md](../skills/phase-workflow/SKILL.md) — `When no phase is in flight its body is the single line`

### What Happens

§2 says the record's body is `No phase in flight.` between phases, but nothing resets it: the
record is committed on the phase branch, merged with it, and §4 needs it until the tag is
pushed. Every repository's default branch kept the last phase's record until this reset.

### Steps To Reproduce

1. Finish any phase through §4.
2. `git show origin/main:docs/PHASE_RECORD.md` still names the merged phase.

### Example Scenario

The next session reads the record and believes a merged phase is still in flight.

### Notes For A Fix

The default branch is protected, so the reset cannot be a direct commit. Either reset it in the
phase's last commit and have §4 read the recorded values from that commit's parent, or say
that the next phase start overwrites it and drop the between-phases rule. Decide with the user.

**Source:** gpt-6.2-sol:high (sol-22), gemini-4-neon-high (neon-c7-11) — repo review, roadmap reset 2026-11-29.

---

<a id="ki-158"></a>

## KI-158 — The --strongest flag switches both reviewers when the user asks for one

**Severity:** Medium
**Likelihood:** Likely
**Path:** Happy Path
**Area:** Code
**Where:** [SKILL.md](../skills/external-review/SKILL.md) — `STRONGEST=""`

### What Happens

The discovery block has one `STRONGEST` variable, passed to both ladders, so asking for Astra
on one review also moves Gemini to Carbon.

### Steps To Reproduce

1. Set `STRONGEST=--strongest` for a review where the user asked for Astra only.
2. Both ladders put their strongest family first.

### Example Scenario

A request for Astra spends Carbon's usage, which runs out, on a review that did not ask for it.

### Notes For A Fix

One variable per reviewer, `CODEX_STRONGEST` and `GEMINI_STRONGEST`, and the text that sets
each. Test the fence with only one set.

**Source:** gpt-6.2-sol:high (sol-10) — repo review, roadmap reset 2026-11-29.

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

# Open Questions

Things not yet settled, decisions first. [ROADMAP.md](ROADMAP.md) carries the one-line index;
this file carries the reasoning.

These are not work items. Each is a decision waiting to be made, a gap in what the tests
prove, or a risk knowingly carried. An entry that turns out to describe defined wrong
behavior with a known fix is a bug — move it to [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

Each entry has a stable ID. When one is settled it leaves this file: into the code plus a
CHANGELOG entry if it changed anything, into KNOWN_ISSUES or ENHANCEMENTS if it became work,
or into "Decisions taken and not taken" in [AGENTS.md](../AGENTS.md) if the answer was to do
nothing. IDs are never reused.

## Kind

The `project-docs` roadmap check reads these levels from the template bundled with `project-docs`, and
refuses any other Kind, and checks that open questions follow its row order. In a project's own
copy this table is for reading: editing it changes nothing.

| Kind | Means |
| ------ | ------- |
| **Decision** | The code does something defensible, but nobody has chosen whether it is right. Asks for an answer. |
| **Verification** | The behavior is probably correct and nothing proves it. Asks for a test, or a deliberate acceptance. |
| **Risk** | Known, understood, accepted for now. Asks for nothing until circumstances change. |

<a id="unk-06"></a>

## UNK-06 — Do the Azure DevOps writes work against the live service?

**Kind:** Verification
**Where:** [repo_manager.py](../skills/phase-workflow/repo_manager.py) — `def invoke(`

Creating a draft PR, marking it ready, completing it and writing the review-record thread go
through `az devops invoke` and `az repos pr update`. The route names and payloads follow
Microsoft's REST documentation and are tested against a fake `az` only: no scratch Azure
DevOps repository was available, by the user's choice.

The first run on Windows against a live repository (2026-12-01) confirmed the read
side: identity, GUID, default branch and merge methods. It raised three points the first live
phase must also check against that repository's policies:

- the PR creator's own vote can count toward the minimum number of reviewers;
- unresolved comment threads block completion, which the record thread must not trip;
- a push requeues build validation, so a fix after review waits for a new build.

**What Settles It:** the first real Azure DevOps phase reads back each write (the draft PR, its
ready state, the completed merge with its merge commit, the closed record thread) and confirms
it; then the "provisional" notes come out of README and phase-workflow, and the next
CHANGELOG release records the confirmation.

<a id="unk-07"></a>

## UNK-07 — Does the dependency scan work on Windows?

**Kind:** Verification
**Where:** [dependency-scan.py](../skills/phase-workflow/dependency-scan.py) — `def scan(`

Three of its tests skip on Windows: the fake scanner replays answers keyed on POSIX paths. The
script itself runs there, but no test shows that a finding reaches the report.

**What Settles It:** a fake scanner keyed on file names rather than paths, run on the Windows
runner, or a real `osv-scanner` run on a Windows machine.

<a id="unk-08"></a>

## UNK-08 — Can an Azure DevOps completion be pinned to its target branch?

**Kind:** Risk
**Where:** [repo_manager.py](../skills/phase-workflow/repo_manager.py) — `def check_target(`

The completion PATCH pins the source commit (`lastMergeSourceCommit`) but not the target
branch. `pr-merge` checks the target just before the PATCH and again after, so a retarget in
between is reported, not prevented. Accepted at plan review (F-30) and raised again at the
phase review.

**What Settles It:** an Azure DevOps API that binds completion to the target branch, or a
retarget seen in practice.

# ROADMAP

<!-- Vocabulary: use "Done" (never "Implemented"). Status terms: Done | In Progress | Planned | Blocked. -->

**What's next.** This file holds only work that has not happened yet, at index level. It does
not describe what shipped or how the code works today.

| Looking for | Read |
| ------------- | ------ |
| Detail on an open bug | [KNOWN_ISSUES.md](KNOWN_ISSUES.md) |
| Detail on a candidate enhancement | [ENHANCEMENTS.md](ENHANCEMENTS.md) |
| Detail on an open question | [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md) |
| What already shipped | [CHANGELOG.md](../CHANGELOG.md) |
| How the code works now | [README.md](../README.md), [ARCHITECTURE.md](ARCHITECTURE.md), [AGENTS.md](../AGENTS.md) |
| Ideas considered and dropped | "Decisions taken and not taken" in [AGENTS.md](../AGENTS.md) |

The tables below are **pointers, not summaries** — ID, title, rating, link. Nothing is
described twice.

An item's whole life is a move: it enters here and its supporting file together, and on
completion is deleted from both, with the record written into the CHANGELOG release being
prepared, or `[Unreleased]` where none is. An
item dropped rather than built moves to "Decisions taken and not taken". IDs are never
reused. Nothing here looks backward — completed phases are CHANGELOG releases.

**Last Updated**: 2026-12-22 (KI-178 and KI-179 filed from a security review of the whole repo)

## Status

The four skills are in daily use, in Claude Code, Codex and Antigravity. phase-workflow also
runs on Azure DevOps, and every skill runs on Windows; UNK-09 is the real external review
there that CI cannot stand in for. Next is ENH-47 for Codex and Antigravity setup. Then the design-review stage, which owns KI-151 and is given
the most time. The rest is grouped edge cases.

## Known Issues

Most severe first, and within a severity the most likely first. Both scales and full detail in [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

| ID | Issue | Likelihood | Severity |
| ---- | ------- | ---------- | ---------- |
| [KI-148](KNOWN_ISSUES.md#ki-148) | Edge cases in phase-workflow's git and evidence helpers | Rare | Critical |
| [KI-151](KNOWN_ISSUES.md#ki-151) | The design-review evidence and grading harness | Likely | High |
| [KI-175](KNOWN_ISSUES.md#ki-175) | Codex reviews with the user's configuration and the repository's credentials | Likely | High |
| [KI-153](KNOWN_ISSUES.md#ki-153) | The repro sandbox grants more than its guarantees say | Rare | High |
| [KI-154](KNOWN_ISSUES.md#ki-154) | The dependency scan can report coverage it does not have | Rare | High |
| [KI-155](KNOWN_ISSUES.md#ki-155) | The roadmap check and the name check misparse some Markdown | Rare | High |
| [KI-165](KNOWN_ISSUES.md#ki-165) | The gate marks the PR ready before its review record is published | Rare | High |
| [KI-168](KNOWN_ISSUES.md#ki-168) | Edge cases in the smoke matrix | Rare | High |
| [KI-170](KNOWN_ISSUES.md#ki-170) | The origin URL repo_manager.py reads can differ from the one git uses | Rare | High |
| [KI-171](KNOWN_ISSUES.md#ki-171) | Windows edge cases in the phase-workflow and project-docs helpers | Rare | High |
| [KI-173](KNOWN_ISSUES.md#ki-173) | Edge cases in repo_manager.py's merge loop, checks and diagnostics | Rare | High |
| [KI-177](KNOWN_ISSUES.md#ki-177) | Windows hardening gaps in external-review's scratchpad and launches | Rare | High |
| [KI-178](KNOWN_ISSUES.md#ki-178) | A phase review sends deleted files from credential-shaped folders to the reviewers | Rare | High |
| [KI-166](KNOWN_ISSUES.md#ki-166) | A review with one eligible reviewer still probes the other | Likely | Medium |
| [KI-167](KNOWN_ISSUES.md#ki-167) | The documented-call tests skip Python helpers and stop at --help | Likely | Medium |
| [KI-172](KNOWN_ISSUES.md#ki-172) | Edge cases in repo_manager.py's Azure DevOps side | Rare | Medium |
| [KI-160](KNOWN_ISSUES.md#ki-160) | Fences and Markdown structure are parsed in several places | Rare | Medium |
| [KI-176](KNOWN_ISSUES.md#ki-176) | Edge cases in external-review's export, capture and review loops | Rare | Medium |
| [KI-179](KNOWN_ISSUES.md#ki-179) | A crafted line can hang the roadmap, name and dependency checks | Rare | Medium |
| [KI-161](KNOWN_ISSUES.md#ki-161) | Doc drift in ARCHITECTURE.md and phase-workflow | Likely | Low |
| [KI-162](KNOWN_ISSUES.md#ki-162) | Gaps in this repository's test suites | Likely | Low |
| [KI-163](KNOWN_ISSUES.md#ki-163) | Review-record rules leave some rows ambiguous | Rare | Low |

## Enhancements

Highest priority first. Priority definitions and full detail in [ENHANCEMENTS.md](ENHANCEMENTS.md).

| ID | Enhancement | Priority | Effort |
| ---- | ------------- | ---------- | -------- |
| [ENH-40](ENHANCEMENTS.md#enh-40) | Make Path required in the roadmap check | Medium | ~2 hours |
| [ENH-45](ENHANCEMENTS.md#enh-45) | Check the release version against the default branch | Medium | ~2 hours |
| [ENH-46](ENHANCEMENTS.md#enh-46) | Compare Astra, Sol, Neon and Carbon as external reviewers | Medium | ~1 day |
| [ENH-47](ENHANCEMENTS.md#enh-47) | Let Claude be the external reviewer when Codex or Gemini runs the workflow | Medium | ~1 day |

## Open Questions

Decisions first, then verification gaps, then accepted risks. Kind definitions and the
reasoning behind each in [OPEN_QUESTIONS.md](OPEN_QUESTIONS.md).

| ID | Question | Kind |
| ---- | ---------- | ------ |
| [UNK-06](OPEN_QUESTIONS.md#unk-06) | Do the Azure DevOps writes work against the live service? | Verification |
| [UNK-09](OPEN_QUESTIONS.md#unk-09) | Does a real external review run on Windows? | Verification |
| [UNK-08](OPEN_QUESTIONS.md#unk-08) | Can an Azure DevOps completion be pinned to its target branch? | Risk |

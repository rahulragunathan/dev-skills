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

**Last Updated**: 2026-11-29 (roadmap reset after a fresh review)

## Status

The four skills are in daily use. Next are fixes to phase-workflow (KI-149, KI-156, KI-157) and
external-review (KI-158), then the design-review stage, which owns KI-151, then Codex support
(KI-150, ENH-47). The rest is grouped edge cases.

## Known Issues

Most severe first, and within a severity the most likely first. Both scales and full detail in [KNOWN_ISSUES.md](KNOWN_ISSUES.md).

| ID | Issue | Likelihood | Severity |
| ---- | ------- | ---------- | ---------- |
| [KI-148](KNOWN_ISSUES.md#ki-148) | Edge cases in phase-workflow's git and evidence helpers | Rare | Critical |
| [KI-149](KNOWN_ISSUES.md#ki-149) | The Bats assertion gate prints 14 on this repository, where it requires 0 | Almost Always | High |
| [KI-150](KNOWN_ISSUES.md#ki-150) | Helper commands need CLAUDE_PLUGIN_ROOT, which a Codex install does not set | Almost Always | High |
| [KI-151](KNOWN_ISSUES.md#ki-151) | The design-review evidence and grading harness | Likely | High |
| [KI-152](KNOWN_ISSUES.md#ki-152) | Edge cases in capture.sh and codex-root.sh | Rare | High |
| [KI-153](KNOWN_ISSUES.md#ki-153) | The repro sandbox grants more than its guarantees say | Rare | High |
| [KI-154](KNOWN_ISSUES.md#ki-154) | The dependency scan can report coverage it does not have | Rare | High |
| [KI-155](KNOWN_ISSUES.md#ki-155) | The roadmap check and the name check misparse some Markdown | Rare | High |
| [KI-156](KNOWN_ISSUES.md#ki-156) | The §4 prune skips the merged phase branch you are on | Almost Always | Medium |
| [KI-157](KNOWN_ISSUES.md#ki-157) | The phase record stays "in flight" on the default branch after the merge | Almost Always | Medium |
| [KI-158](KNOWN_ISSUES.md#ki-158) | The --strongest flag switches both reviewers when the user asks for one | Likely | Medium |
| [KI-159](KNOWN_ISSUES.md#ki-159) | Edge cases in the review loops, preflight and progress.sh | Rare | Medium |
| [KI-160](KNOWN_ISSUES.md#ki-160) | Fences and Markdown structure are parsed in several places | Rare | Medium |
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

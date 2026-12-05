# Enhancements

Candidate work, highest priority first. [ROADMAP.md](ROADMAP.md) carries the one-line index;
this file carries enough detail to pick an item up without digging.

Each entry has a stable ID — use it in branch names (`feature/enh-01-<slug>`) and in the
CHANGELOG entry that closes it. How an entry enters, ships or is dropped is in
[ROADMAP.md](ROADMAP.md).

## Priority

The `project-docs` roadmap check reads these levels, in row order, from the template bundled with
`project-docs`. In a project's own copy this table is for reading: editing it changes nothing.

Priority is about value, not urgency. Effort is a rough estimate — a session, or days.

| Level | Means |
| ------- | ------- |
| **High** | Closes a gap hit during real use. |
| **Medium** | Worth doing when the area is already open. Removes a sharp edge or a duplication. |
| **Low** | Tidying. Do it while passing through. |

---

<a id="enh-49"></a>

## ENH-49 — Run external-review on Windows

**Priority:** High · **Effort:** ~2 days
**Where:** [codex-ladder.py](../skills/external-review/codex-ladder.py) — `json.loads(path.read_text(encoding="utf-8"))` · **Regression Net:** `skills/external-review/tests/`

### What It Is

external-review cannot run one review on Windows. The Codex ladder is empty (cp1252
decoding), every probe fails (`deadline.py` calls Unix-only `os.killpg`), a Gemini prompt over
about 32 KB exceeds the Windows command-line cap, and the Codex export breaks on drive-letter
paths and the 260-character path limit. Its suites report in CI without failing on Windows.

### Why It Matters

A phase run on a Windows machine has no external review there; the review has to run from
another machine.

### Notes For The Work

The work: UTF-8 in the external-review helpers, a Job Object for `deadline.py` so a
timeout ends the whole process tree, a long-path-safe export module that refuses names Windows
cannot hold, the Gemini prompt on stdin once a probe shows no tool can run that way, the
scratchpad locked with `icacls`, `progress.sh` reading file times with GNU `stat` too, and the
sandbox test fixed on hosted macOS. Then the suites become required on all three CI runners;
today they report without failing on every one. The shared Windows rules and the CI workflow
already exist from 2.7.0.

**Source:** the user — Windows handoff, 2026-11-30.

---

<a id="enh-40"></a>

## ENH-40 — Make Path required in the roadmap check

**Priority:** Medium · **Effort:** ~2 hours
**Where:** [roadmap.py](../skills/project-docs/roadmap.py) — `OPTIONAL_FIELDS = {"KI": ["Path", "Area"]}` · **Regression Net:** `skills/project-docs/tests/roadmap.bats`

### What It Is

Make `check` report a missing Path, and drop the `Almost always` spelling from `OLD_SPELLINGS`.
Do not move Path into `FIELDS`: that list also drives the ROADMAP mirror and the sort key, so
every index would then fail with `rating mismatch: KI-nn Path`. Add the presence check beside
`optional_problems` instead. Decide at the same time whether Area becomes required too.

### Why It Matters

While Path is optional, a known issue can be filed without saying whether it breaks the Happy
Path, which is the one fact the blocking rule turns on.

### Notes For The Work

Do it only after every repository's entries carry a Path and the new spelling; otherwise their
`check` starts failing. The 2026-11-29 roadmap reset rebuilt every repository's entries with
both, so this is now unblocked. The tests that guard
the optional reading (`check accepts an entry without a Path or an Area`, `check accepts the old
spelling of Almost Always`) change with it; keep the one that proves Path stays out of the index.
Corrected in pass 1 (gpt-6.2-astra:high, gemini-4-neon-high).

**Source:** the user's decision during this phase's design, review-triage phase, 2026-11-26.

---

<a id="enh-45"></a>

## ENH-45 — Check the release version against the default branch

**Priority:** Medium · **Effort:** ~2 hours
**Where:** [phase-workflow/SKILL.md](../skills/phase-workflow/SKILL.md) — `Decide the version now` · **Regression Net:** `skills/phase-workflow/tests/phase-git.bats`

### What It Is

The release check compares `plugin.json`'s version with the newest CHANGELOG heading. A change to the skills that forgets both edits keeps them equal and passes. Compare the candidate version with the default branch's as well, and fail when the plugin's files changed but the version did not.

### Why It Matters

An installed plugin updates only when `plugin.json`'s version changes, so a release that forgets the bump reaches no one, and nothing says so.

### Notes For The Work

Read the default branch's `plugin.json` with `git show origin/<default>:.claude-plugin/plugin.json` in phase-workflow's release step rather than in a unit test, which should not depend on remote state. Being in the workflow, it covers drawio and any other plugin released through a phase.

**Source:** gpt-6.2-astra:high — plan review (C-24), plugins-from-account phase, 2026-11-28.

---

<a id="enh-46"></a>

## ENH-46 — Compare Astra, Sol, Neon and Carbon as external reviewers

**Priority:** Medium · **Effort:** ~1 day
**Where:** [external-review/SKILL.md](../skills/external-review/SKILL.md) — `The default reviewers are Sol and Neon` · **Regression Net:** `skills/external-review/tests/codex-ladder.bats`

### What It Is

Run the four models on the same material and compare what each finds: how many findings, how many survive verification, how many are Rare or Unusual Input, and how much the models overlap. Then decide whether Sol and Neon stay the defaults. Test a second variable on the same material: the full rubric against a prompt scoped to functional regressions, security flaws and edge-case logic errors.

### Why It Matters

Sol and Neon became the defaults on 2026-11-29 because Astra's and Carbon's usage runs out, not because they review as well. The PR review records so far show Astra with 268 findings of its own: 49% Rare, and 2 rejected. Neon has 75 of its own: 55% Rare, and 6 rejected. The two agree on 61 more. Sol has no phase-review data. A scoped prompt may cut the noise, but it may also drop the doc-drift findings that often hold up here.

### Notes For The Work

Use one finished phase diff with a known set of confirmed findings, so recall can be measured as well as noise. Run each model at `high` effort, with the same prompt and chunks, and grade the findings blind to the model. Count by the triage fields, Path and Likelihood, since those decide whether a finding blocks. The 2026-11-29 roadmap reset was a first trial of Sol: across six repositories Sol raised 218 findings and Neon 347, and of the old known issues checked row by row, Sol found 26 of 32 again and Neon 9.

**Source:** the user — after the plugins-from-account phase, 2026-11-29.

---

<a id="enh-47"></a>

## ENH-47 — Let Claude be the external reviewer when Codex or Gemini runs the workflow

**Priority:** Medium · **Effort:** ~1 day
**Where:** [external-review/SKILL.md](../skills/external-review/SKILL.md) — `Independence follows the diff's author` · **Regression Net:** `skills/external-review/tests/preflight.bats`

### What It Is

external-review always calls the `codex` and `agy` CLIs. Run from Codex or Antigravity, the harness's own model is one of those two, so a phase driven there gets one independent reviewer at most. Make the reviewer set depend on the harness: the two models that are not running the session review, with Claude through `claude -p` as one of them. A `--self` option names the running harness, so its model is left out.

### Why It Matters

Codex and Antigravity setup comes next, and they will run phases with this skill. Without the change, every phase run there ends with partial coverage at best.

### Notes For The Work

Follow `claude -p`'s print-mode contract, as the Gemini loop does for `agy`: inline the material, say it must not use tools, deny every tool, and pin the model and effort. The ladder, coverage and authorship rules stay as they are; only the reviewer list changes.

**Source:** the user — programme step 6b (reviewer-neutral external review), filed 2026-11-29.

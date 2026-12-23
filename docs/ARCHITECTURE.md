# Architecture

How this plugin is put together today. Planned work is in [ROADMAP.md](ROADMAP.md); what
already shipped is in [CHANGELOG.md](../CHANGELOG.md).

## What this is

A plugin of four agent skills. Each exposes a `SKILL.md` that the agent reads and follows.
Shell helpers implement review capture, reviewer discovery, preflight and invocation, mutation
restoration, release checks, and each step of the phase gate and merge cycle. Python helpers rank the reviewer models, read the rung file, keep the review scratchpad
private, write the Codex export, build Gemini's request and judge its answer, handle reviewer
deadlines, read the phase record, scan dependencies with `osv-scanner`, set up and edit roadmap files, check the names docs
mention, and run the design-review test tooling.
`docs/build_architecture.py` generates the module diagram.

There is no application entry point. A module here is a skill directory, with an invocation as
its interface. A `SKILL.md` names each helper as `${SKILL_DIR}/<name>`, which the agent replaces
with the folder holding that `SKILL.md`; a helper finds its siblings from its own path. No tool
sets a variable for this, so the same text runs in Claude Code, Codex and Antigravity. A helper
takes its inputs as arguments, flags in the step scripts, and reads no shell variable an earlier
command set. What does cross commands is in files: the phase record in the repository, and the
review scratchpad's rung file, prompts and answers. Verification covers both executable
behavior and agreement between the instructions and the commands they tell a reader to run.

![Module map](architecture.png)

Regenerate the diagram from its source rather than editing the XML: run
`python3 docs/build_architecture.py`, then validate and render `docs/architecture.drawio` with
`/drawio:create-diagram`, which knows where its scripts are installed.

## Module table

Ordered most-stable-first: what sits at the top changes only when the user changes their mind,
what sits at the bottom changes when someone else ships a new CLI.

| Unit | Responsibility | Interface | Depends on |
| --- | --- | --- | --- |
| `phase-workflow` | Run a phase from plan review to merge | the `phase-workflow` skill; `phase-record.py`, `dependency-scan.py`, `publish-release.sh`, `mutation-restore.sh`, `bats_assertions.py`, and one script per step from phase start's discovery (`discover-repo.sh`) to the merge cycle, `codex-review.sh` among them, and `repo_manager.py`, which makes every GitHub or Azure DevOps call for them | `design-review`, `project-docs`, `external-review`, `gh` or `az`, `osv-scanner`, `codex` |
| `project-docs` | Keep a project's docs by tense, its roadmap files on request, and the name check | the `project-docs` skill; `roadmap.py`, `name_check.py` | `git` |
| `design-review` | Decide structure at plan time and re-check it at phase end | the `design-review` skill, `plan` or `phase` mode | `drawio:create-diagram` |
| `external-review` | Get a review from other models of a plan, a phase diff or the repo | the `external-review` skill, `plan`, `phase` or `repo` mode | `project-docs`, `codex`, `agy` |

**Expected change:** a new external reviewer. Adding one edits `external-review`, and today
also `phase-workflow`, which names the reviewer pair in its skip rules — that second edit is the
coupling to remove if this expectation is to hold.

**Shared state:** external-review's rung file, which discovery writes and the review loops, the probe and phase-workflow's Codex correctness pass read, in the review scratchpad. Otherwise the skills write to the repository they run in and
to temporary directories. The one exception is the docs pass, which also updates docs about the
project kept in the folder that holds the repository; the hand-off names each such edit, since
the phase diff cannot show it.

## How the four fit together

`phase-workflow` orchestrates; `design-review`, `project-docs` and `external-review` are called
by it at defined points and are useful on their own. `external-review` also files through
`project-docs` where a repository has roadmap files. The dependency is mostly one way:
`external-review repo` runs on a repository that has never seen a phase. It is not clean,
though — `design-review` and `external-review` reference workflow stages by number and
`phase-workflow` names the reviewer pair, so the skills are more coupled than the call graph
suggests.

Machine setup — permissions, the global standards, backups, local model backends and project
environments — lives outside this plugin, so these skills assume nothing it installs.

## External tools

`codex`, `agy` and `drawio:create-diagram` are each invoked by exactly one skill, and a missing one
degrades that step rather than blocking the workflow. `external-review` reports its
[coverage classification](../skills/external-review/SKILL.md#coverage-classification);
`design-review` records "no diagram" and carries on. **The host's CLI is the exception and is
required:** `phase-workflow` cannot open or merge a PR without `gh` (GitHub) or `az` (Azure
DevOps), so it is preflighted before the first phase-start mutation rather than discovered at
merge time. `repo_manager.py` is the only file that calls either, and it prints GitHub's field
names and values for both, so the step scripts compare them the same way on either host.

The reviewers are also the one place this repository sends its own source to a third party.
The bundle procedure in `external-review` excludes credential-shaped files, skips symlinks
before reading them, and disables diff conversion filters, in every mode. One gap is known: a
deleted file inside a credential-shaped folder is sent (KI-178). The Codex export
carries every tracked file not excluded by name, so a committed credential reaches Codex
(KI-175).

## Testing

The suites run against scratch repositories and temporary directories:

| Skill | Executable checks |
| --- | --- |
| `external-review` | bundle capture, pruned export, discovery's rung file, both review loops, preflight, both model ladders, the scratchpad lock, reviewer deadlines, Gemini's stream-json request and completion rule |
| `phase-workflow` | mutation restoration, release checks, the step scripts (gate, release tag, merge, prune, record checks, red check, Codex review), phase-record parsing, dependency scan against recorded `osv-scanner` answers and, on Windows CI, a real pinned one, bats assertion enumeration |
| `project-docs` | roadmap set-up, edits, rating scales and reference verification; the name check |
| `design-review` | transcript handling, fixture evaluation, Results writer, rollup tooling |
| repo | the plugin name appears only in the manifests, README, CHANGELOG, phase record and smoke matrix; every script a SKILL.md calls exists, takes the flags it is given and runs from a copy of the plugin at a path with a space, with no `CLAUDE_PLUGIN_ROOT`; nothing names the roadmap machinery's old paths; the release test runs when its file runs directly; skill text holds no argument placeholders or zsh traps, and every fence a suite runs is marked |

Run them with:

```bash
bats skills/*/tests
python3 -X utf8 -m unittest discover tests
```

All tests must pass; none is intentionally left red. CI runs every suite, each required, on
macOS, Linux and Windows (Git Bash) for every pull request, plus Python 3.9 on Windows and on
macOS, where the suites run under macOS's own bash 3.2. On Windows the suites make real symbolic
links, so they need Developer Mode turned on or an elevated Git Bash, as the hosted runners have.

`tests/smoke-matrix.sh` is not part of the suites: it installs the plugin in Claude Code, Codex or
Antigravity and runs a model session, so it runs before a PR is marked ready (AGENTS.md).

The skills themselves are prose, so they are tested by running scenarios against a fresh
agent: `design-review/tests/` holds seven, each with failure conditions written to judge the
design an agent *produces* rather than what it says about it.

# Phase record

**The phase in flight, and nothing else.** Written at `phase-workflow` §2 step 3, preserved across
sessions, and read back at §4 for `MERGE_METHOD`. It is overwritten at each phase start, never
appended. When no phase is in flight the body is the single line `No phase in flight.`

---

## Pre-setup batch: run the plugins from Codex and Antigravity

| Key | Value |
| --- | --- |
| `ORIGIN_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `ORIGIN_PUSH_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `REPO` | `rahulragunathan/dev-skills` |
| `DEFAULT_BRANCH` | `main` |
| `PHASE_BRANCH` | `feature/pre-setup` |
| `MERGE_METHOD` | `squash` |
| Branched from | `origin/main` at `7960ee6` |
| Started | 2026-11-29 |
| Plan | `~/.claude/plans/2026-11-29-pre-setup-plan.md` |
| `PR` | 24 |
| Release | 2.6.0 |

Companion repositories in this phase, each with its own record: `rahulragunathan/drawio` and
`rahulragunathan/dev-setup`, both on `feature/pre-setup`. Merge order: this one, then drawio, then
dev-setup.

What the phase did: KI-150, KI-164 and ENH-48 closed. Every helper is named from `${SKILL_DIR}`;
sixteen blocks became flag-taking scripts, and no step reads a variable an earlier command set.
§3 step 2 maps each pass to each tool; in Codex the correctness pass runs `codex-review.sh`, from
a shared clone, outside Codex's own sandbox. Deviations from the plan: `codex-review.sh` was not
planned (the `codex-root.sh` export has no history for `codex review`); four more blocks than
planned became scripts, after `/code-review high`; the smoke matrix records Codex's review step
as a gap (the user's choice), since a `codex exec` session cannot leave the sandbox.

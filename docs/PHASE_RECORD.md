# Phase record

**The phase in flight, and nothing else.** Written at `phase-workflow` §2 step 3, preserved across
sessions, and read back at §4 for `MERGE_METHOD`. It is overwritten at each phase start, never
appended. When no phase is in flight the body is the single line `No phase in flight.`

---

## Azure DevOps support

| Key | Value |
| --- | --- |
| `ORIGIN_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `ORIGIN_PUSH_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `REPO` | `rahulragunathan/dev-skills` |
| `DEFAULT_BRANCH` | `main` |
| `PHASE_BRANCH` | `feature/azure-devops` |
| `MERGE_METHOD` | `squash` |
| Branched from | `origin/main` at `e5e2990` |
| Started | 2026-11-30 |

`squash` is the first allowed method in the order squash, rebase, merge. The plan lives in
`~/.claude/plans/2026-11-30-azure-devops-windows-plan.md`; this is its phase 1 of 2.

Phase-workflow runs on Azure DevOps through a new `repo_manager.py`, and the phase-workflow and
project-docs scripts run on Windows (Git Bash), checked by a new CI workflow on three platforms.

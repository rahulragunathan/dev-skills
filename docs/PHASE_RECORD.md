# Phase record

**The phase in flight, and nothing else.** Written at `phase-workflow` §2 step 3, preserved across
sessions, and read back at §4 for `MERGE_METHOD`. It is overwritten at each phase start, never
appended. When no phase is in flight the body is the single line `No phase in flight.`

---

## External review on Windows

| Key | Value |
| --- | --- |
| `ORIGIN_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `ORIGIN_PUSH_URL` | `git@github.com:rahulragunathan/dev-skills.git` |
| `HOST` | `github` |
| `REPO` | `rahulragunathan/dev-skills` |
| `REPO_ID` | `` |
| `DEFAULT_BRANCH` | `main` |
| `PHASE_BRANCH` | `feature/windows-external-review` |
| `MERGE_METHOD` | `squash` |
| Branched from | `origin/main` at `81280cf` |
| Started | 2026-12-04 |

`squash` is the first allowed method in the order squash, rebase, merge. The plan lives in
`~/.claude/plans/2026-12-01-windows-external-review-plan.md`.

The phase makes external-review run on Windows (ENH-49) and requires every suite on every CI
runner, with KI-174, KI-159, KI-152, KI-169, part of KI-171 and UNK-07 beside it. No real
review runs on Windows in this phase: the Windows VM has no Codex or Antigravity, so ENH-49
closes on the Windows CI jobs plus a real review on the Mac, and a new open question records
the Windows run.

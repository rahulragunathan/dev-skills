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
| `PR` | 27 |
| `Release` | 2.8.0 |

`squash` is the first allowed method in the order squash, rebase, merge. The plan lives in
`~/.claude/plans/2026-12-01-windows-external-review-plan.md`.

The phase makes external-review run on Windows (ENH-49) and requires every suite on every CI
runner, with KI-174, KI-159, KI-152, KI-169, part of KI-171 and UNK-07 beside it. No real
review runs on Windows in this phase: the Windows VM has no Codex or Antigravity, so ENH-49
closes on the Windows CI jobs plus a real review on the Mac, and a new open question records
the Windows run.

### Task 0 spike (2026-12-04, macOS, agy 1.5.24, codex-cli 0.174.0)

`tests/agy-probe.sh` holds the probes; all four cases passed with `gemini-4-neon-high`.

- **Deny-all settings work.** `--settings` with `permissions.deny` holding `read_file(*)`,
  `write_file(*)`, `command(*)`, `unsandboxed(*)`, `read_url(*)`, `execute_url(*)`,
  `download_url(*)` and `mcp(*)` blocked a read, a write and a command, both in the default
  mode and under `--dangerously-skip-permissions`. A refused call still shows in the stream as a
  tool step: `state` `ACTIVE`, then `ERROR` with `permission check failed`. A tool that ran ends
  `DONE`. So the completion rule fails a pair on a tool step that reached `DONE`, not on a
  refused attempt (a narrowing of the plan's "no tool step").
- **The prompt goes on stdin as one stream-json message.** `--input-format stream-json
  --output-format stream-json`, with `{"event":"user","message":{"content":[{"type":"text",
  "text":…}]}}` on one line, carried a 108 KB prompt whole (the answer quoted its tail marker).
  Plain text on stdin with `--input-format text` and no `-p` also worked; stream-json was chosen
  for its documented framing. `-p` takes the next word as its prompt, so `-p` with stdin fails.
- **A cut-off looks like success.** On `--print-timeout` agy exits 0, its `result` has status
  `SUCCESS` and an empty `response`, and stderr carries
  `[agy] print timeout after … returning partial output` and an `AGY_ERROR` line with
  `"reason":"print_timeout"`. The completion rule needs the stderr check and a non-empty answer.
- **Allow-rules need an explicit deny for the canary.** `write_file(<fixture>)` plus
  `command(echo)` let the session write in the fixture; `write_file(<sibling>)` in `deny` kept
  the sibling canary out. Without that deny, auto mode wrote canaries both inside the workspace
  and in another temp folder: agy allows new files there by default. `--mode default` is not a
  valid value in 1.5.24 (`accept-edits`, `auto`, `plan`).
- **Native Windows executables exist.** Antigravity's Windows installer puts `agy.exe` in
  `%LOCALAPPDATA%\agy\bin`. Codex publishes `codex-x86_64-pc-windows-msvc.exe` on its GitHub
  releases, and its npm package carries `bin/codex.exe` behind the `codex.cmd` shim. Not run on
  a Windows machine: the new open question covers it.

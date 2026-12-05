#!/usr/bin/env python3
"""Talk to agy in stream-json: build the request, the deny-all settings, and judge the answer.

    python3 -I -X utf8 agy_stream.py request PROMPT_FILE REQUEST_FILE
    python3 -I -X utf8 agy_stream.py settings SETTINGS_FILE
    python3 -I -X utf8 agy_stream.py verdict STREAM_FILE STDERR_FILE ANSWER_FILE

request writes the one-line user event agy reads on stdin (`--input-format stream-json`) and
prints its size in bytes, the exact count sent. The prompt is never an argument, so its size is
not bounded by the command line (about 32 KB on Windows). A prompt that is not UTF-8, or holds
only whitespace, is refused (exit 1).

settings writes the session settings that deny agy every tool (`--settings`). A reviewer
answers from the text it was sent; a tool that reads, writes or runs is refused before it runs.

verdict applies the one completion rule gemini-loop.sh and preflight.sh share, to a stream agy
wrote with `--output-format stream-json` and exit 0. The answer is complete only when:

- every line is a JSON object;
- exactly one `result` event arrives, it is the last line, and its status is SUCCESS;
- its response holds more than whitespace;
- stderr carries no cut-off notice (agy's print timeout returns a partial answer and exits 0);
- no tool step reached DONE. A tool the settings refused ends in ERROR and did nothing.

It prints `done`, `cut-off — <reason>` or `failed — <reason>`, and exits 0, 2 or 1; 3 when the
only fault is an empty answer, which a caller may read as a silent failure and look to stderr for
the reason. Only `done` writes ANSWER_FILE, holding the response. Exit 64 on usage.
"""
from __future__ import annotations

import json
import os
import re
import sys

DENY_ALL = {"permissions": {"allow": [], "ask": [], "deny": [
    "read_file(*)", "write_file(*)", "command(*)", "unsandboxed(*)",
    "read_url(*)", "execute_url(*)", "download_url(*)", "mcp(*)"]}}
CUT_OFF = re.compile(r"^\[agy\] print timeout after .*returning partial output"
                     r"|^AGY_ERROR .*\"reason\"\s*:\s*\"print_timeout\"", re.M)
DONE, FAILED, CUT, EMPTY = 0, 1, 2, 3
USAGE = 64


def utf8_stdio() -> None:
    """Use UTF-8 with LF line endings on the standard streams, whatever the locale says.

    On Windows the locale is cp1252 and print() writes CRLF, which a bash caller then reads.
    """
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        if stream is not None:
            stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")


def write_new(path: str, data: bytes) -> None:
    """Write data to path through a sibling, so a reader never sees half of it."""
    part = path + ".tmp"
    with open(part, "wb") as f:
        f.write(data)
    os.replace(part, path)


def request(prompt_file: str, request_file: str) -> int:
    with open(prompt_file, "rb") as f:
        raw = f.read()
    try:
        prompt = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        print(f"refused: the prompt is not UTF-8 ({exc.reason} at byte {exc.start})")
        return FAILED
    if not prompt.strip():
        print("refused: the prompt holds only whitespace")
        return FAILED
    event = {"event": "user", "message": {"content": [{"type": "text", "text": prompt}]}}
    data = (json.dumps(event, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
    write_new(request_file, data)
    print(len(data))
    return DONE


def settings(settings_file: str) -> int:
    write_new(settings_file, (json.dumps(DENY_ALL, indent=2) + "\n").encode("utf-8"))
    return DONE


def judge(stream: bytes, err: str) -> tuple[int, str, str]:
    """(code, reason, answer) for one finished agy run."""
    if CUT_OFF.search(err):
        return CUT, "agy reported a print timeout and returned a partial answer", ""
    # Records end at a newline byte only: str.splitlines() would also break at U+2028 and other
    # Unicode line breaks, which JSON allows unescaped inside a string.
    try:
        lines = stream.decode("utf-8").split("\n")
    except UnicodeDecodeError:
        return FAILED, "the stream is not UTF-8", ""
    result, seen_result, tool_ran = None, False, None
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            event = json.loads(line)
        except ValueError:
            return FAILED, f"line {number} is not JSON", ""
        if not isinstance(event, dict):
            return FAILED, f"line {number} is not a JSON object", ""
        if seen_result:
            return FAILED, f"line {number} comes after the result", ""
        kind = event.get("event")
        if kind == "result":
            result, seen_result = event.get("result"), True
        elif kind == "step_update":
            step = event.get("step_update") or {}
            if not isinstance(step, dict):
                return FAILED, f"line {number} has a step_update that is not an object", ""
            if step.get("step_type") == "tool" and step.get("state") == "DONE":
                tool_ran = tool_ran or step.get("tool_name") or "a tool"
    if tool_ran:
        return FAILED, f"{tool_ran} ran, though the settings deny every tool", ""
    if not seen_result:
        return FAILED, "no result event", ""
    if not isinstance(result, dict) or not isinstance(result.get("response"), str):
        return FAILED, "the result event is not in the documented form", ""
    if result.get("status") != "SUCCESS":
        return FAILED, f"the result's status is {result.get('status')!r}", ""
    if not result["response"].strip():
        return EMPTY, "the answer is empty", ""
    return DONE, "", result["response"]


def verdict(stream_file: str, err_file: str, answer_file: str) -> int:
    try:
        with open(stream_file, "rb") as f:
            stream = f.read()
        with open(err_file, encoding="utf-8", errors="replace") as f:
            err = f.read()
    except OSError as exc:
        print(f"failed — cannot read {exc.filename}: {exc.strerror}")
        return FAILED
    code, reason, answer = judge(stream, err)
    if code == DONE:
        write_new(answer_file, answer.encode("utf-8"))
        print("done")
    else:
        print(f"{'cut-off' if code == CUT else 'failed'} — {reason}")
    return code


def main(argv: list[str]) -> int:
    utf8_stdio()
    commands = {"request": (request, 2), "settings": (settings, 1), "verdict": (verdict, 3)}
    if not argv or argv[0] not in commands or len(argv) - 1 != commands[argv[0]][1]:
        print("usage: agy_stream.py request PROMPT REQUEST | settings FILE"
              " | verdict STREAM STDERR ANSWER", file=sys.stderr)
        return USAGE
    try:
        return commands[argv[0]][0](*argv[1:])
    except OSError as exc:
        print(f"failed — {exc.filename}: {exc.strerror}")
        return FAILED


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

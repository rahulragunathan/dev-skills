#!/usr/bin/env python3
"""The stream-json side of a fake agy, so a test's fake speaks the protocol the real one does.

    python3 -I -X utf8 agy-fake.py prompt < REQUEST     print the prompt text the request carries
    python3 -I -X utf8 agy-fake.py emit < ANSWER        print a stream whose result is ANSWER

emit writes the events agy 1.5.20 writes for a one-turn answer (init, the user step, the
response step, the result), shaped like fixtures/agy-stream/valid.ndjson. An ANSWER that already
starts with a stream event is passed through unchanged, so a fake can replay a recording.
Independent of agy_stream.py, the code under test.
"""
from __future__ import annotations

import json
import sys


def event(kind: str, body: dict) -> str:
    return json.dumps({"event": kind, kind: body}, separators=(",", ":"))


def main(argv: list[str]) -> int:
    for stream in (sys.stdin, sys.stdout):
        stream.reconfigure(encoding="utf-8", newline=None if stream is sys.stdin else "\n")
    if argv == ["prompt"]:
        line = sys.stdin.readline()
        print(json.loads(line)["message"]["content"][0]["text"] if line.strip() else "", end="")
        return 0
    if argv == ["emit"]:
        answer = sys.stdin.read()
        if answer.startswith('{"event"'):
            sys.stdout.write(answer)
            return 0
        conversation = "00000000-0000-0000-0000-000000000000"
        print(event("init", {"model": "fake", "cwd": "/work", "tools": []}))
        print(event("step_update", {"conversation_id": conversation, "step_index": 0,
                                    "state": "DONE", "step_type": "user_input"}))
        print(event("step_update", {"conversation_id": conversation, "step_index": 1,
                                    "state": "DONE", "step_type": "agent_response",
                                    "text_delta": answer}))
        print(event("result", {"conversation_id": conversation, "status": "SUCCESS",
                               "response": answer, "num_turns": 1}))
        return 0
    print("usage: agy-fake.py prompt | emit", file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Dispatch a task through the BUILT cowork and print what came back.

This is the dogfood: cowork-v2 is how work gets handed to a reviewing agent
while cowork-v2 is being built. If it cannot do this, it is not finished —
and every rough edge shows up here first, on us.

    scripts/dispatch.py <backend> <task-file-or-'-'> [--config PATH]

Reads the task from a file (or stdin with `-`) rather than argv, because a
review brief is long and multi-line and shell quoting is the wrong place to
find that out.
"""

import json
import os
import pathlib
import subprocess
import sys
import tempfile

DEFAULT_CONFIG = pathlib.Path.home() / ".cowork" / "config.toml"


def binary() -> str:
    root = pathlib.Path(__file__).resolve().parent.parent
    # The PINNED build first, and this is not a convenience.
    #
    # The plan rewrites the spawner and makes dispatch non-blocking — the very
    # code that runs these dispatches. Rebuilding the tool between milestones
    # means a bug introduced in one breaks the tool needed for the next, and
    # nothing tells you which broke first. So dogfooding runs on a binary from a
    # known-green commit until the whole plan lands.
    built = sorted(pathlib.Path.home().glob(
        "Library/Developer/Xcode/DerivedData/cowork-*/Build/Products/Debug/cowork"))
    for candidate in [root / ".dogfood/cowork-pinned", *built, root / ".build/debug/cowork"]:
        if os.access(candidate, os.X_OK):
            return str(candidate)
    sys.exit("no built cowork found — build it in Xcode first")


def ask(call, environment, timeout=None):
    """One session: handshake, one tool call, read the reply, close."""
    messages = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                    "clientInfo": {"name": "dogfood", "version": "1"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": call},
    ]
    server = subprocess.Popen([binary()], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, env=environment, text=True)
    for message in messages:
        server.stdin.write(json.dumps(message) + "\n")
    server.stdin.flush()
    try:
        for line in server.stdout:
            reply = json.loads(line)
            if reply.get("id") == 2:
                return reply.get("result") or reply.get("error")
    finally:
        server.kill()
        server.wait()
    return None


def text(result):
    return "\n".join(b.get("text", "") for b in (result or {}).get("content", []))


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    backend, source = sys.argv[1], sys.argv[2]
    config = DEFAULT_CONFIG
    if "--config" in sys.argv:
        config = pathlib.Path(sys.argv[sys.argv.index("--config") + 1])

    task = sys.stdin.read() if source == "-" else pathlib.Path(source).read_text()

    # Records outside the repo, so dogfooding never writes into the tree it is
    # reviewing.
    records = pathlib.Path(tempfile.gettempdir()) / "cowork-dogfood-records"
    environment = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(records))

    print(f"→ dispatching to {backend} (blocking until it finishes)", file=sys.stderr)
    dispatched = ask({"name": "dispatch",
                      "arguments": {"task": task, "backend": backend, "workspace": None}},
                     environment)
    identifier = text(dispatched)
    if (dispatched or {}).get("isError"):
        sys.exit(f"dispatch refused: {identifier}")
    print(f"→ {identifier}", file=sys.stderr)

    print(text(ask({"name": "status", "arguments": {"id": identifier}}, environment)))


if __name__ == "__main__":
    main()

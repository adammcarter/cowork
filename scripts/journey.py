#!/usr/bin/env python3
"""The real journey.

An MCP client calls `dispatch`, a real opencode job runs against the live oMLX
server, and the call comes back saying it succeeded — then one that fails, and
it says that instead.

Not a unit test. This drives the BUILT BINARY over real stdio with a real agent
behind it, and it is the only thing that proves any of the rest.

    scripts/journey.py <path to built cowork>
"""

import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OMLX = "http://192.168.1.69:8062/v1/models"

# `isolate` is parsed but performed by nothing yet — Configuration reports it as
# `parsedButNotPerformed` — so the worker's config directory is handed over
# through the env table, which is what that key is for and honest about what
# this build actually does.
CONFIG = """
[cli.opencode]
executable = "{home}/.opencode/bin/opencode"
args = ["run", "{{task}}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"

  [cli.opencode.env]
  XDG_CONFIG_HOME = "{root}/.runner/config"

# The failing half. A dispatch that fails must come back FAILED, never as cowork
# breaking — a lifecycle with only a happy ending gets built wrong.
[cli.refuses]
executable = "/bin/sh"
args = ["-c", "echo 'the worker declined' >&2; exit 3", "{{task}}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"
"""


def ask(binary, environment, call, timeout):
    """One session: handshake, one tool call, read the reply, close."""
    messages = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                    "clientInfo": {"name": "journey", "version": "1"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": call},
    ]
    server = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, env=environment, text=True)
    for message in messages:
        server.stdin.write(json.dumps(message) + "\n")
    server.stdin.flush()

    # Read until the answer to id 2 arrives. stdin stays open the whole time:
    # closing it shuts the server down, and a dispatch still in flight would go
    # unanswered.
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
    return "\n".join(block.get("text", "") for block in (result or {}).get("content", []))


def main():
    binary = sys.argv[1] if len(sys.argv) > 1 else None
    if not binary or not os.access(binary, os.X_OK):
        sys.exit("usage: journey.py <path to built cowork>")

    print("=== oMLX reachable? ===")
    try:
        with urllib.request.urlopen(OMLX, timeout=5) as answer:
            served = [m["id"] for m in json.load(answer)["data"]]
        print(f"yes — serving {len(served)} models, including {served[0]}\n")
    except Exception as unreachable:
        sys.exit(f"oMLX is not reachable: {unreachable}\n"
                 "Refusing to run: a shell command exiting 0 would prove the "
                 "machinery, but it is NOT the opencode journey and must not be "
                 "recorded as one.")

    run = pathlib.Path(tempfile.mkdtemp(prefix="cowork-journey-"))
    try:
        (run / "config.toml").write_text(
            CONFIG.format(home=pathlib.Path.home(), root=ROOT))
        environment = dict(os.environ,
                           COWORK_CONFIG=str(run / "config.toml"),
                           COWORK_RECORDS=str(run / "dispatches"))

        print("=== 1. dispatch a real opencode job ===")
        dispatched = ask(binary, environment, {
            "name": "dispatch",
            "arguments": {"task": "Reply with exactly the word READY and nothing else.",
                          "backend": "opencode", "workspace": None}}, timeout=600)
        identifier = text(dispatched)
        print(f"isError: {dispatched.get('isError', False)}")
        print(f"id: {identifier}\n")
        if not identifier.startswith("d_"):
            sys.exit(f"FAILED: no identifier came back — {dispatched}")

        print("=== 2. status reads it back, in a SECOND process ===")
        reported = ask(binary, environment, {
            "name": "status", "arguments": {"id": identifier}}, timeout=30)
        print(text(reported) + "\n")

        print("=== 3. dispatch one that fails ===")
        failing = ask(binary, environment, {
            "name": "dispatch",
            "arguments": {"task": "anything", "backend": "refuses",
                          "workspace": None}}, timeout=60)
        failed_id = text(failing)
        print(f"isError: {failing.get('isError', False)}  "
              f"(a failing WORKER is not cowork failing)")
        print(f"id: {failed_id}\n")

        print("=== 4. and it says failed, not broken ===")
        print(text(ask(binary, environment, {
            "name": "status", "arguments": {"id": failed_id}}, timeout=30)) + "\n")

        print("=== the records cowork wrote ===")
        for path in sorted((run / "dispatches").rglob("*")):
            if path.is_file():
                print(f"  {path.relative_to(run)}")
    finally:
        shutil.rmtree(run, ignore_errors=True)


if __name__ == "__main__":
    main()

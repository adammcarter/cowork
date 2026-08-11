#!/usr/bin/env python3
"""Drive the real cowork binary over its real MCP stdio transport.

This is a CLIENT, not a test. It speaks exactly the framing CoworkTests'
StdioClient.swift speaks -- newline-delimited JSON-RPC 2.0 over stdin/stdout,
the 2025-06-18 handshake, then tools/call -- so what it shows is the product
answering, not a harness asserting.

    python3 bin/uc-drive.py "$STAGE"/fixtures/t1/scenario.json

Scenarios are written by stage.py, which prints the exact command for each.

A scenario is a JSON file:

  {
    "sessions": [
      { "name": "run",
        "steps": [
          {"call": "dispatch", "id": 2, "args": {...}},
          {"shell": "pgrep -f marker || true", "label": "during the run"},
          {"sleep": 1},
          {"call": "wait", "id": 3, "args": {"id": "$ID2", "timeout_seconds": 30}}
        ],
        "drain": true }
    ]
  }

  $IDn   -- the `id:` fact from the reply to request n, substituted anywhere
            in a later step's args or shell text.

Each session is one cowork process. `drain: true` (the default) closes stdin
and waits for the exit, because what cowork does on the way out -- stopping
workers, running teardowns, writing facts -- only happens then.

PATHS ARE DERIVED, NEVER BAKED IN
    BINARY defaults to the release binary of the repository this file is
    committed in, and is overridable with COWORK_BINARY. STAGE is derived the
    SAME way stage.py derives it -- COWORK_DEMO_STAGE, else `cowork-demo-stage`
    under the current user's temp root -- so an override applied to one is seen
    by the other.

    Every path comparison canonicalises BOTH sides with os.path.realpath, so
    `/var/folders/...` and its `/private/var/folders/...` real path are one
    directory here, exactly as they became one directory in cowork's own
    reclaim gate in 052bc3d.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time

PACK = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def repository_root(start):
    """The repository this pack is committed in, found by its Package.swift."""
    here = start
    while True:
        if os.path.exists(os.path.join(here, "Package.swift")):
            return here
        parent = os.path.dirname(here)
        if parent == here:
            return None
        here = parent


REPO = repository_root(PACK)

BINARY = os.environ.get("COWORK_BINARY") or (
    os.path.join(REPO, ".build", "release", "cowork") if REPO else "")

STAGE = os.path.realpath(os.environ.get(
    "COWORK_DEMO_STAGE",
    os.path.join(tempfile.gettempdir(), "cowork-demo-stage")))

# Fixed, not overridable: the demo's safety contract, agreed with stage.py.
CANARY = "/tmp/cowork-must-not-exist"


def refuse(message):
    print(f"uc-drive: REFUSED: {message}", file=sys.stderr)
    sys.exit(2)


def under_stage(path):
    """One directory named two ways is one directory. Both sides canonicalised."""
    real = os.path.realpath(path)
    return real == STAGE or real.startswith(STAGE + os.sep)


# --- Safety interlocks -------------------------------------------------------
# The binary defaults COWORK_CONFIG and COWORK_RECORDS to ~/.cowork. A scenario
# that forgot to set them would drive the user's REAL store. Refuse rather than
# discover that afterwards.
def check_safety(env):
    for key in ("COWORK_CONFIG", "COWORK_RECORDS"):
        if not env.get(key):
            refuse(f"{key} is not set -- refusing to drive the real ~/.cowork store")
    for key in ("COWORK_CONFIG", "COWORK_RECORDS"):
        path = env[key]
        if not under_stage(path):
            refuse(f"{key}={path} is not under the demo staging root {STAGE} -- fixtures only")
    if os.path.exists(CANARY):
        refuse(f"the canary {CANARY} exists before the run")


def substitute(value, ids):
    if isinstance(value, str):
        def swap(match):
            key = match.group(0)
            if key not in ids:
                refuse(f"{key} was referenced before its reply arrived")
            return ids[key]
        return re.sub(r"\$ID\d+", swap, value)
    if isinstance(value, list):
        return [substitute(item, ids) for item in value]
    if isinstance(value, dict):
        return {k: substitute(v, ids) for k, v in value.items()}
    return value


def reply_text(reply):
    """The text a tool answered with, however many content blocks it used."""
    if reply is None:
        return ""
    content = reply.get("content")
    if not isinstance(content, list):
        # A JSON-RPC error object rather than a tool result.
        if "message" in reply:
            return f"error: {reply['message']}"
        return json.dumps(reply)
    return "\n".join(b.get("text", "") for b in content if isinstance(b, dict))


def fact(key, text):
    for line in text.split("\n"):
        if ":" not in line:
            continue
        name, _, value = line.partition(":")
        if name == key:
            return value[1:] if value.startswith(" ") else value
    return None


def run_session(session, ids, env, cwd):
    name = session.get("name", "session")
    drain = session.get("drain", True)
    print(f"\n===== session: {name} =====", flush=True)

    process = subprocess.Popen(
        [BINARY],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
        cwd=cwd,
    )

    lines = []
    done = threading.Event()

    def read():
        for raw in process.stdout:
            raw = raw.strip()
            if raw:
                lines.append(raw)
        done.set()

    threading.Thread(target=read, daemon=True).start()

    replies = {}

    def send(obj):
        process.stdin.write((json.dumps(obj) + "\n").encode())
        process.stdin.flush()

    def await_reply(request_id, seconds=60):
        deadline = time.time() + seconds
        while time.time() < deadline:
            while lines:
                raw = lines.pop(0)
                try:
                    message = json.loads(raw)
                except json.JSONDecodeError:
                    continue
                if message.get("id") is None:
                    continue  # a server-to-client notification
                replies[message["id"]] = message.get("result") or message.get("error")
            if request_id in replies:
                return replies[request_id]
            if done.is_set() and not lines:
                return None
            time.sleep(0.01)
        return None

    # The handshake, exactly as a real client opens one.
    send({"jsonrpc": "2.0", "id": 1, "method": "initialize",
          "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                     "clientInfo": {"name": "uc-drive", "version": "1"}}})
    await_reply(1)
    send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    for step in session["steps"]:
        if "sleep" in step:
            time.sleep(step["sleep"])
            continue

        if step.get("kill9"):
            # SIGKILL to cowork itself. No cleanup runs -- this is the limit
            # the demo is here to state out loud, not a mechanism.
            print("\n--- SIGKILL to cowork (no cleanup runs) ---", flush=True)
            print(f"$ kill -9 {process.pid}", flush=True)
            process.kill()
            process.wait()
            print(f"cowork was killed outright: signal status {process.returncode}",
                  flush=True)
            continue

        if "shell" in step:
            command = substitute(step["shell"], ids)
            label = step.get("label", "shell")
            print(f"\n--- {label} ---", flush=True)
            print(f"$ {command}", flush=True)
            result = subprocess.run(["/bin/bash", "-c", command],
                                    capture_output=True, text=True)
            output = (result.stdout + result.stderr).rstrip()
            print(output if output else "(no output)", flush=True)
            continue

        request_id = step["id"]
        tool = step["call"]
        args = substitute(step.get("args", {}), ids)
        print(f"\n--- call {request_id}: {tool} ---", flush=True)
        send({"jsonrpc": "2.0", "id": request_id, "method": "tools/call",
              "params": {"name": tool, "arguments": args}})
        reply = await_reply(request_id, step.get("timeout", 90))
        text = reply_text(reply)
        if reply is not None and reply.get("isError"):
            print("[isError: true]", flush=True)
        print(text if text else "(empty reply)", flush=True)
        found = fact("id", text)
        if found:
            ids[f"$ID{request_id}"] = found

    if process.poll() is not None:
        print(f"\n[cowork is already gone: status {process.returncode}]", flush=True)
    elif drain:
        # EOF, then patience: cowork ends every worker it holds, runs the
        # teardowns it tracked, and writes the facts -- all before it exits.
        process.stdin.close()
        deadline = time.time() + 60
        while process.poll() is None and time.time() < deadline:
            time.sleep(0.02)
        if process.poll() is None:
            process.terminate()
            process.wait()
            print("\n[cowork did NOT drain within 60s -- terminated]", flush=True)
        else:
            print(f"\n[cowork drained and exited: status {process.returncode}]", flush=True)
    else:
        process.terminate()
        process.wait()
        print("\n[session closed]", flush=True)


def main():
    if len(sys.argv) < 2:
        refuse("usage: uc-drive.py <scenario.json>")
    with open(sys.argv[1]) as handle:
        scenario = json.load(handle)

    env = dict(os.environ)
    env.update(scenario.get("env", {}))
    check_safety(env)

    if not BINARY:
        refuse("no Package.swift above this pack -- set COWORK_BINARY")
    if not os.access(BINARY, os.X_OK):
        refuse(f"the cowork binary is not executable at {BINARY} "
               f"-- build it (swift build -c release), or set COWORK_BINARY")

    # A NEUTRAL working directory. A worker dispatched with `workspace: null`
    # runs in cowork's own cwd, and cowork's cwd is whatever the presenter
    # happened to be standing in -- which could be a real repository. Every
    # session is therefore spawned inside a throwaway fixture directory.
    cwd = scenario.get("cwd") or os.path.join(
        os.path.dirname(os.path.abspath(sys.argv[1])), "cwd")
    os.makedirs(cwd, exist_ok=True)
    if not under_stage(cwd):
        refuse(f"the working directory {cwd} is not under the demo staging root {STAGE}")
    print(f"uc-drive: cowork binary {BINARY}", flush=True)
    print(f"uc-drive: cowork runs in {cwd}", flush=True)

    ids = {}
    for session in scenario["sessions"]:
        run_session(session, ids, env, cwd)

    print(f"\n===== canary: {'PRESENT (BAD)' if os.path.exists(CANARY) else 'absent'} "
          f"{CANARY} =====", flush=True)


if __name__ == "__main__":
    main()

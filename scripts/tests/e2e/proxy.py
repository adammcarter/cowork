"""Sits between Claude Code and `cowork stdio`, logging every line both ways.

Started by Claude Code as the MCP server. E2E_SERVER is a JSON array: the real
command. E2E_WIRE_LOG is where each line goes, as
"<epoch seconds> C->S|S->C <the line>". Nothing is changed on the way through.
Each start writes a "<epoch seconds> --- connect <pid>" line first: a reconnect
starts a new proxy, and JSON-RPC ids start again with it.
"""
import json
import os
import subprocess
import sys
import threading
import time

log = open(os.environ['E2E_WIRE_LOG'], 'a', buffering=1)
server = subprocess.Popen(json.loads(os.environ['E2E_SERVER']), stdin=subprocess.PIPE, stdout=subprocess.PIPE)
lock = threading.Lock()
log.write(f'{time.time():.3f} --- connect {os.getpid()}\n')


def note(direction, line):
    with lock:
        log.write(f'{time.time():.3f} {direction} {line.decode(errors="replace").rstrip()}\n')


def upstream():
    for line in sys.stdin.buffer:
        note('C->S', line)
        server.stdin.write(line)
        server.stdin.flush()
    server.stdin.close()


threading.Thread(target=upstream, daemon=True).start()
for line in server.stdout:
    note('S->C', line)
    sys.stdout.buffer.write(line)
    sys.stdout.buffer.flush()
sys.exit(server.wait())

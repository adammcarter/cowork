"""The SDK session in a process of its own, on real stdio.

Run with one mode:

  hangup       the worker surface is sent one finish and its stdin is closed
               at once, as a harness winding down closes it: the report still
               lands, finish is answered, and the process exits 0.
  pair         a parent session is sent two calls and its stdin closed after
               both are answered: it answers both and exits 0.
  diagnostics  a parent session with one refused role file runs a task to its
               end, then its stdin is closed: each event word is one stderr
               line, said once, nothing private reaches stderr, no logging
               message reaches stdout, and it exits 0.

It runs the MCPProbe test executable (swift build --build-tests builds it),
whose daemon is in-process and deterministic. Every file it makes is under a
temporary folder in /tmp.
"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

mode = sys.argv[1]
assert mode in ('hangup', 'pair', 'diagnostics'), mode
root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/MCPProbe', root / '.build/out/Products/Debug/MCPProbe']
probe = next((p.resolve() for p in candidates if p.exists()), None)
assert probe, 'build the tests first: swift build --build-tests'

DISPATCH = 'd_00000000000000000000000001'
META = {
    'io.modelcontextprotocol/protocolVersion': '2026-07-28',
    'io.modelcontextprotocol/clientInfo': {'name': 'test', 'version': '1'},
    'io.modelcontextprotocol/clientCapabilities': {},
}
TASK_META = dict(META, **{'io.modelcontextprotocol/clientCapabilities':
                          {'extensions': {'io.modelcontextprotocol/tasks': {}}}})
WORDS = ['configuration.loaded', 'role.refused', 'worker.spawned',
         'worker.reaped', 'bound.expired', 'settlement.faulted']
# An escape sequence and a bidi override in a role file's name.
HOSTILE = 'evil' + chr(0x1B) + '[31m' + chr(0x202E) + '.role'


def line(value):
    return (json.dumps(value) + chr(10)).encode()


def call(ident, name, arguments, meta=META):
    return {'jsonrpc': '2.0', 'id': ident, 'method': 'tools/call',
            'params': {'name': name, 'arguments': arguments, '_meta': meta}}


def replies(text):
    return [json.loads(row) for row in text.splitlines() if row.strip()]


def hangup(temp):
    journal = temp / 'journal.log'
    finish = call(2, 'finish', {'outcome': 'succeeded', 'summary': 'Done', 'deliverables': []})
    run = subprocess.run([str(probe)], input=line(finish), capture_output=True, timeout=30,
                         env={'COWORK_DISPATCH_ID': DISPATCH, 'COWORK_PROBE_JOURNAL': str(journal)})
    assert run.returncode == 0, run
    assert 'declare' in journal.read_text(), journal.read_text()
    answer = next(r for r in replies(run.stdout.decode()) if r.get('id') == 2)
    assert answer['result']['structuredContent']['declared'] is True, answer


def pair(temp):
    child = subprocess.Popen([str(probe)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, env={})
    child.stdin.write(line(call(2, 'dispatch_status', {'id': DISPATCH})))
    child.stdin.write(line({'jsonrpc': '2.0', 'id': 3, 'method': 'tools/list', 'params': {'_meta': META}}))
    child.stdin.flush()
    answered = [json.loads(child.stdout.readline()) for _ in range(2)]
    child.stdin.close()
    rest = child.stdout.read().decode()
    assert child.wait(timeout=30) == 0
    assert not rest.strip(), rest
    status = next(r for r in answered if r.get('id') == 2)
    assert status['result']['structuredContent']['id'] == DISPATCH, status


def diagnostics(temp):
    roles = temp / 'roles'
    roles.mkdir()
    (roles / HOSTILE).write_bytes(b'not a role')
    child = subprocess.Popen([str(probe)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, env={'COWORK_PROBE_ROLES': str(roles)})
    child.stdin.write(line(call(1, 'probe_watch', {}, TASK_META)))
    child.stdin.flush()
    said = []
    for raw in child.stderr:
        said.append(raw.decode())
        if ' worker.reaped ' in said[-1]:
            break
    child.stdin.close()
    said.append(child.stderr.read().decode())
    stdout = child.stdout.read().decode()
    assert child.wait(timeout=30) == 0
    stderr = ''.join(said)
    for word in WORDS:
        count = sum(1 for row in stderr.splitlines() if row.split(' ')[2:3] == [word])
        assert count == 1, (word, stderr)
    assert 'PRIVATE-' not in stderr, stderr
    assert 'notifications/message' not in stdout, stdout


with tempfile.TemporaryDirectory(prefix='cprobe-', dir='/tmp') as temporary:
    {'hangup': hangup, 'pair': pair, 'diagnostics': diagnostics}[mode](Path(temporary))
print('stdio-probe ' + mode + ': green')

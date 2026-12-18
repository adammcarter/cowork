"""The real binary says a refused role once, escaped, as it starts.

stdio runs with an empty configuration and, beside it, a role directory
holding one file it refuses, whose name carries an escape sequence and a
bidi override. One tools/list is answered, stdin is closed, stderr is read to
its end and the daemon it started is stopped. The refusal is said exactly
once, as one escaped line, and no raw escape or override reaches stderr. All
configuration, records and daemon state live under /tmp.
"""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'

ESCAPE, OVERRIDE = chr(0x1B), chr(0x202E)
META = {
    'io.modelcontextprotocol/protocolVersion': '2026-07-28',
    'io.modelcontextprotocol/clientInfo': {'name': 'test', 'version': '1'},
    'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}},
}

with tempfile.TemporaryDirectory(prefix='crole-', dir='/tmp') as temporary:
    temp = Path(temporary)
    config = temp / 'config.toml'
    config.write_text('schema = 1' + chr(10))
    config.chmod(0o600)
    roles = temp / 'roles'
    roles.mkdir()
    (roles / ('evil' + ESCAPE + '[31m' + OVERRIDE + '.role')).write_bytes(b'not a role')
    environment = {
        'COWORK_CONFIG': str(config),
        'COWORK_RECORDS': str(temp / 'records'),
        'COWORK_SESSION': 'diagnostics',
        'HOME': str(temp),
    }
    child = subprocess.Popen([str(binary), 'stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, env=environment)
    try:
        request = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list', 'params': {'_meta': META}}
        child.stdin.write((json.dumps(request) + chr(10)).encode())
        child.stdin.flush()
        answered = False
        for line in child.stdout:
            if b'"tools"' in line:
                answered = True
                break
        child.stdin.close()
        stderr = child.stderr.read().decode()
        child.wait(timeout=30)
    finally:
        if child.poll() is None:
            child.kill()
        subprocess.run([str(binary), 'stop'], env=environment, capture_output=True, timeout=60)
    refusals = [row for row in stderr.splitlines() if row.startswith('cowork: warning role.refused ')]
    assert answered, stderr
    assert len(refusals) == 1, stderr
    assert 'evil' + chr(92) + 'u{1B}[31m' + chr(92) + 'u{202E}.role' in refusals[0], stderr
    assert ESCAPE not in stderr and OVERRIDE not in stderr, stderr
print('role-refusal: green')

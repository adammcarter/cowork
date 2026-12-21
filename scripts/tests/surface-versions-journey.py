"""Every MCP surface of the real executable speaks 2026-07-28 only.

Run with one surface, stdio or worker. A client offering an older
revision, by initialize or in a request's _meta, is refused with the SDK's
unsupported-version error and the session goes on answering 2026-07-28. All
configuration, records and daemon state live under /tmp.
"""
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time

surface = sys.argv[1]
assert surface in ('stdio', 'worker'), surface
root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'
tools = {'worker': {'tell_parent', 'ask_parent', 'finish'}}


def meta(version):
    return {'io.modelcontextprotocol/protocolVersion': version,
            'io.modelcontextprotocol/clientInfo': dict(name='versions', version='1'),
            'io.modelcontextprotocol/clientCapabilities': {}}


with tempfile.TemporaryDirectory(prefix='cv-', dir='/tmp') as temporary:
    temp = Path(temporary)
    config = temp / 'config.toml'
    config.write_text('schema = 1\n')
    config.chmod(0o600)
    env = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(temp / 'records'),
               COWORK_SESSION='versions')
    env.pop('COWORK_DISPATCH_ID', None)
    if surface == 'worker':
        env['COWORK_DISPATCH_ID'] = 'd_01HZX3Q5RK000000000000000C'
    stderr = (temp / 'stderr').open('w+')
    process = subprocess.Popen([str(binary), surface], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=stderr, env=env, bufsize=0)
    pending = [b'']

    def ask(index, method, params):
        process.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method, params=params)) + '\n').encode())
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if not select.select([process.stdout], [], [], .1)[0]:
                continue
            chunk = os.read(process.stdout.fileno(), 1 << 20)
            if not chunk:
                raise AssertionError('server exited: ' + str(process.poll()))
            pending[0] += chunk
            while b'\n' in pending[0]:
                line, pending[0] = pending[0].split(b'\n', 1)
                answer = json.loads(line)
                if answer.get('id') == index:
                    return answer
        raise AssertionError('response timeout: ' + method)

    def refused(answer, version):
        error = answer.get('error')
        assert error and 'result' not in answer, answer
        assert error['code'] == -32022, answer
        assert error['data'] == dict(requested=version, supported=['2026-07-28']), answer

    try:
        for index, version in enumerate(['2024-11-05', '2025-06-18', '2025-11-25'], start=1):
            refused(ask(index, 'initialize', dict(protocolVersion=version, capabilities={},
                                                   clientInfo=dict(name='versions', version='1'))), version)
        refused(ask(10, 'tools/list', dict(_meta=meta('2025-06-18'))), '2025-06-18')
        print(surface, 'refuses every older revision with -32022', flush=True)
        listed = ask(11, 'tools/list', dict(_meta=meta('2026-07-28')))
        names = {tool['name'] for tool in listed['result']['tools']}
        if surface == 'worker':
            assert names == tools['worker'], names
        else:
            assert 'dispatch_start' in names and not names & tools['worker'], names
        print(surface, 'still answers 2026-07-28 after the refusals', flush=True)
        process.stdin.close()
        assert process.wait(timeout=10) == 0
        print('versions ' + surface + ': green', flush=True)
    finally:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=5)
        stderr.seek(0)
        said = stderr.read()
        if said:
            print('stderr:', said, flush=True)
        stderr.close()
        if (temp / 'run/config.toml.sock').exists():
            try:
                daemon = int((temp / 'run/config.toml.pid').read_text())
            except (OSError, ValueError):
                daemon = None
            try:
                answered = subprocess.run([str(binary), 'stop'], env=env, capture_output=True,
                                          timeout=35).returncode == 0
            except subprocess.TimeoutExpired:
                answered = False
            # A daemon that would not stop is ended by pid, so a red run
            # leaves nothing behind it.
            if not answered and daemon:
                try:
                    os.kill(daemon, signal.SIGKILL)
                except ProcessLookupError:
                    pass

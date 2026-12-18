"""A real stop signal ends the daemon's attached worker and orphans nothing.

The Swift suite proves the stop on a hand-delivered one, so no test process
ever signals itself. This is the real path: the kernel's SIGTERM, through the
daemon's real signal watch, to a worker that really runs. Everything lives
under /tmp; nothing reads or writes ~/.cowork.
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

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'


def gone(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    return False


def waited(condition, seconds, what):
    deadline = time.monotonic() + seconds
    while not condition():
        assert time.monotonic() < deadline, what
        time.sleep(.01)


with tempfile.TemporaryDirectory(prefix='cs-', dir='/tmp') as temporary:
    temp = Path(temporary)
    config = temp / 'config.toml'
    config.write_text('''schema = 1
[cli.sleeper]
approval = "auto"
executable = "/bin/sleep"
args = ["30"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''')
    config.chmod(0o600)
    records = temp / 'records'
    env = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(records), COWORK_SESSION='stop-journey')
    env.pop('COWORK_DISPATCH_ID', None)
    processes = []
    worker = None

    def launch(extra):
        stderr = (temp / ('stderr-' + str(len(processes)))).open('w+')
        process = subprocess.Popen([str(binary)] + extra, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=stderr, env=env, bufsize=0)
        processes.append((process, stderr))
        return process

    meta = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientInfo': dict(name='stop-journey', version='1'),
            'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}

    def request(process, method, params, index):
        params = dict(params, _meta=meta)
        process.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method, params=params))+'\n').encode())
        pending = b''
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            ready, _, _ = select.select([process.stdout], [], [], .1)
            if not ready:
                continue
            chunk = os.read(process.stdout.fileno(), 65536)
            if not chunk:
                raise AssertionError('server exited: ' + str(process.poll()))
            pending += chunk
            while b'\n' in pending:
                line, pending = pending.split(b'\n', 1)
                answer = json.loads(line)
                if answer.get('id') == index:
                    assert 'error' not in answer, answer
                    return answer['result']
        raise AssertionError('response timeout: ' + method)

    try:
        daemon = launch(['serve'])
        waited(lambda: (temp / 'run/config.toml.sock').exists() or daemon.poll() is not None, 10,
               'daemon readiness timeout')
        assert daemon.poll() is None, 'daemon exited before readiness'
        parent = launch(['stdio'])
        task = request(parent, 'tools/call', dict(name='dispatch_start', arguments=dict(
            task='brief', backend='sleeper', workspace=None, intent='stop signal proof')), 1)
        assert task.get('resultType') == 'task', task
        identifier = request(parent, 'tools/call', dict(name='dispatch_status', arguments=dict(
            id=task['taskId'])), 2)['structuredContent']['id']
        record_file = records / 'dispatches' / identifier / 'record.json'

        def running_pid():
            try:
                return json.loads(record_file.read_text()).get('pid')
            except (FileNotFoundError, json.JSONDecodeError):
                return None
        waited(lambda: running_pid() is not None, 10, 'the worker never started')
        worker = running_pid()
        assert not gone(worker), 'the worker is not running before the stop'

        os.kill(daemon.pid, signal.SIGTERM)

        assert daemon.wait(timeout=10) == 0, 'the daemon did not depart cleanly on SIGTERM'
        waited(lambda: gone(worker), 5, 'the worker was orphaned')
        record = json.loads(record_file.read_text())
        ending = record.get('ending') or {}
        assert ending.get('reason') == 'cowork was stopped', record
        print('stop-signal: green', flush=True)
    finally:
        # The stdio parent may start a successor daemon once its own goes:
        # anything still running from this journey's folder is ended by pid.
        for process, _ in processes:
            if process.poll() is None:
                process.kill()
        found = subprocess.run(['pgrep', '-f', str(temp)], capture_output=True, text=True).stdout.split()
        for leftover in found:
            try:
                os.kill(int(leftover), signal.SIGKILL)
            except ProcessLookupError:
                pass
        if worker and not gone(worker):
            try:
                os.killpg(worker, signal.SIGKILL)
            except ProcessLookupError:
                pass
        for process, log in reversed(processes):
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
            log.seek(0)
            text = log.read()
            if text:
                print('stderr:', text, flush=True)
            log.close()

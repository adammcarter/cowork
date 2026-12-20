"""Real stdio acceptance. All configuration, logs and daemon state live under /tmp."""
import base64
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import time
import sys

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'

with tempfile.TemporaryDirectory(prefix='cd-', dir='/tmp') as temporary:
    temp = Path(temporary)
    config = temp / 'config.toml'
    config.write_text('''schema = 1
[cli.echo]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "i=0; while [ ! -e %s/release ] && [ $i -lt 1200 ]; do /bin/sleep 0.05; i=$((i+1)); done; printf survived; printf errors >&2"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % temp)
    config.chmod(0o600)
    records = temp / 'records'
    env = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(records), COWORK_SESSION='binary-journey')
    args = [str(binary)]
    processes = []
    pid = None

    def launch(extra=(), overrides=None):
        stderr = (temp / ('stderr-' + str(len(processes)))).open('w+')
        process = subprocess.Popen(args + list(extra), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=stderr, env=overrides or env, bufsize=0)
        processes.append((process, stderr))
        return process

    # MCP 2026-07-28 from a client that runs tasks: no initialize, and a launch
    # answers with a task whose id every parent tool takes for its dispatch.
    meta = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientInfo': dict(name='binary-journey', version='1'),
            'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}

    def request(process, method, params, index):
        params = dict(params, _meta=meta)
        process.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method, params=params))+'\n').encode())
        pending = b''
        deadline = time.monotonic() + 20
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
                    assert not answer.get('result', {}).get('isError'), answer
                    print(method, json.dumps(answer), flush=True)
                    return answer['result']
        raise AssertionError('response timeout: '+method)

    def call(process, name, arguments, index):
        return request(process, 'tools/call', dict(name=name, arguments=arguments), index)['structuredContent']

    worker = None
    try:
        daemon = launch(['serve'])
        deadline = time.monotonic() + 10
        while not (temp / 'run/config.toml.pid').exists():
            assert daemon.poll() is None, 'daemon exited before readiness'
            assert time.monotonic() < deadline, 'daemon readiness timeout'
            time.sleep(.01)
        parent = launch(['stdio'])
        request(parent, 'tools/list', {}, 1)
        pid = int((temp / 'run/config.toml.pid').read_text())
        task = request(parent, 'tools/call', dict(name='dispatch_start', arguments=dict(
            task='brief', backend='echo', workspace=None, workers='detached', intent='detached proof')), 2)
        assert task.get('resultType') == 'task' and task.get('status') == 'working', task
        identifier = call(parent, 'dispatch_status', dict(id=task['taskId']), 3)['id']
        record_file = records / 'dispatches' / identifier / 'record.json'
        record = json.loads(record_file.read_text())
        worker = record['pid']
        assert os.getsid(worker) == worker, 'worker has no independent session'
        if sys.argv[1] == 'crash':
            os.kill(pid, signal.SIGKILL)
        else:
            stopped = subprocess.run(args + ['stop'], env=env, capture_output=True, timeout=10)
            assert stopped.returncode == 0, stopped.stderr
            assert b'detached workers remain running' in stopped.stdout, stopped.stdout
        daemon.wait(timeout=10)
        os.kill(worker, 0)
        successor = launch(['serve'])
        next_client = launch(['stdio'])
        # The worker finishes when told, not after a sleep of its own: it must outlive
        # its daemon and still be running when the successor adopts it, which a slow
        # machine can take longer than any fixed sleep allows. A session is served only
        # once the successor has adopted what it found, so from its first answer on the
        # worker is the successor's, and may finish.
        request(next_client, 'tools/list', {}, 99)
        os.kill(worker, 0)
        (temp / 'release').touch()
        # No wait tool: read the status until the successor reports the ending.
        deadline, index = time.monotonic() + 15, 100
        while True:
            index += 1
            waited = call(next_client, 'dispatch_status', dict(id=identifier), index)
            if waited['completed'] or time.monotonic() > deadline:
                break
            time.sleep(0.1)
        assert waited['completed'] is True, waited
        assert waited['state'] == 'succeeded', waited
        for source, expected in [('stdout', b'survived'), ('stderr', b'errors')]:
            output = call(next_client, 'dispatch_output', dict(id=identifier, source=source), 5)
            assert base64.b64decode(output['content']) == expected, output
        record = json.loads(record_file.read_text())
        assert record['completion']['processObserved'], record
        assert (records / 'dispatches' / identifier / 'output.json').exists()
        print('detached: green', flush=True)
    finally:
        if worker:
            try: os.killpg(worker, signal.SIGKILL)
            except ProcessLookupError: pass
        for process, log in reversed(processes):
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
        # The first client, left attached to the daemon that went, starts one of
        # its own: no child of ours, but this folder's configuration says it is ours.
        listed = subprocess.run(['ps', '-axo', 'pid=,command='], capture_output=True, text=True)
        for line in listed.stdout.splitlines():
            found, _, command = line.strip().partition(' ')
            if str(config) in command and int(found) != os.getpid():
                try: os.kill(int(found), signal.SIGKILL)
                except ProcessLookupError: pass
        for process, log in processes:
            log.seek(0)
            print(log.read())
            log.close()
        # Nothing naming this run's folder may outlive it.
        deadline = time.monotonic() + 5
        while True:
            listed = subprocess.run(['ps', '-axo', 'pid=,command='], capture_output=True, text=True)
            left = [line for line in listed.stdout.splitlines()
                    if str(temp) in line and int(line.split()[0]) != os.getpid()]
            if not left:
                break
            assert time.monotonic() < deadline, 'left running: %s' % left
            time.sleep(.05)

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

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'

with tempfile.TemporaryDirectory(prefix='cb-', dir='/tmp') as temporary:
    temp = Path(temporary)
    config = temp / 'config.toml'
    config.write_text('''schema = 1
[cli.echo]
approval = "auto"
executable = "/bin/echo"
args = ["{task}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"
''')
    config.chmod(0o600)
    records = temp / 'records'
    env = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(records), COWORK_SESSION='binary-journey')
    env.pop('COWORK_DISPATCH_ID', None)
    args = [str(binary)]
    processes = []
    pid = None
    stopped_cleanly = False

    def launch(extra=(), overrides=None):
        stderr = (temp / ('stderr-' + str(len(processes)))).open('w+')
        process = subprocess.Popen(args + list(extra), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=stderr, env=overrides or env, bufsize=0)
        processes.append((process, stderr))
        return process

    # Every request speaks MCP 2026-07-28 and says the client runs tasks, as an
    # interactive Claude Code does: there is no initialize, and a launch answers
    # with a task the client polls.
    meta = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientInfo': dict(name='binary-journey', version='1'),
            'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}
    counter = [100]

    def request(process, method, params, index=None):
        if index is None:
            counter[0] += 1
            index = counter[0]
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

    def started(process, name, arguments, index):
        answer = request(process, 'tools/call', dict(name=name, arguments=arguments), index)
        assert answer.get('resultType') == 'task' and answer.get('status') == 'working', answer
        return answer['taskId']

    def settled(process, task):
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            read = request(process, 'tasks/get', dict(taskId=task))
            if read['status'] != 'working':
                assert read['status'] == 'completed', read
                assert not read['result'].get('isError'), read
                return read['result']['structuredContent']
            time.sleep(.1)
        raise AssertionError('task never settled: ' + task)

    try:
        parent = launch(['stdio'])
        names = {t['name'] for t in request(parent, 'tools/list', {}, 2)['tools']}
        pid = int((temp / 'run/config.toml.pid').read_text())
        assert os.getsid(pid) == pid, 'daemon did not detach'
        assert len(names) == 10 and 'dispatch_wait' not in names, names
        task = started(parent, 'dispatch_start', dict(task='binary-echo-proof', backend='echo', workspace=None,
                                                      intent='real binary acceptance'), 3)
        start = settled(parent, task)
        identifier = start['id']
        assert start['completed'] is True, start
        output = call(parent, 'dispatch_output', dict(id=identifier, source='stdout'), 5)
        assert 'bytes' not in output, output
        assert base64.b64decode(output['content']).endswith(b'binary-echo-proof\n'), output
        status = call(parent, 'dispatch_status', dict(id=identifier), 6)
        assert status['state'] == 'succeeded' and status['completed'], status
        parent.stdin.close()
        assert parent.wait(timeout=5) == 0
        os.kill(pid, 0)  # daemon survives the stdio client
        child = launch(['worker'], dict(env, COWORK_DISPATCH_ID=identifier))
        assert {t['name'] for t in request(child, 'tools/list', {}, 2)['tools']} == {'tell_parent', 'ask_parent', 'finish'}
        child.stdin.close()
        assert child.wait(timeout=5) == 0
        state = subprocess.run(args + ['status'], env=env, capture_output=True, timeout=5)
        assert state.returncode == 0 and 'running' in state.stdout.decode(), state
        stopped = subprocess.run(args + ['stop'], env=env, capture_output=True, timeout=35)
        assert stopped.returncode == 0, stopped.stderr.decode()
        assert not (temp / 'run/config.toml.sock').exists()
        print('detached pid', pid, 'survived parent EOF and stopped cleanly', flush=True)
        pid = None
        stopped_cleanly = True
        bad = subprocess.run(args + ['worker'], env=env, capture_output=True, timeout=5)
        assert bad.returncode == 78 and b'COWORK_DISPATCH_ID' in bad.stderr, bad
        typo = subprocess.run(args + ['stdioo'], env=env, capture_output=True, timeout=5)
        assert typo.returncode == 64, typo
        # A bare cowork is a person asking what it does: help on stdout, exit 0,
        # and no session, so no daemon is started behind it.
        bare = subprocess.run(args, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
        assert bare.returncode == 0 and b'stdio' in bare.stdout and b'connect' not in bare.stdout, bare
        assert not (temp / 'run/config.toml.sock').exists(), 'a bare cowork started a daemon'
        for argv in (['connect'], ['nonsense'], ['connect', '--config', str(config), '--records', str(records)]):
            unknown = subprocess.run(args + argv, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
            assert unknown.returncode == 64 and ("unknown command '%s'" % argv[0]).encode() in unknown.stderr, unknown
        foreground = launch(['serve'])
        deadline = time.monotonic() + 5
        while not (temp / 'run/config.toml.sock').exists() and time.monotonic() < deadline:
            time.sleep(.02)
        assert foreground.poll() is None and (temp / 'run/config.toml.sock').exists()
        assert os.getsid(foreground.pid) != foreground.pid, 'foreground unexpectedly detached'
        stopped = subprocess.run(args + ['daemon', 'stop'], env=env, capture_output=True, timeout=35)
        assert stopped.returncode == 0, stopped.stderr.decode()
        assert foreground.wait(timeout=5) == 0
        print('foreground serve and daemon stop: green', flush=True)
        badconfig = temp / 'bad.toml'
        badconfig.write_text('schema = 999')
        rejected = subprocess.run(args + ['serve', '--config', str(badconfig)], env=env,
                                  capture_output=True, timeout=5)
        assert rejected.returncode == 78, rejected
        print('invalid configuration exits 78: green', flush=True)
        print('journey: green', flush=True)
    finally:
        for process, stderr in processes:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=5)
            stderr.seek(0)
            diagnostic = stderr.read()
            if diagnostic:
                print('stderr:', diagnostic, flush=True)
            stderr.close()
        # A red before the stop answered leaves the detached daemon running,
        # even one whose pid this journey never got to read: end it by pid.
        if pid is None and not stopped_cleanly:
            try:
                pid = int((temp / 'run/config.toml.pid').read_text())
            except (OSError, ValueError):
                pid = None
        if pid:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        log = temp / 'run/cowork-test.log'
        if log.exists() and log.stat().st_size:
            print('daemon:', log.read_text(), flush=True)

"""Real-process journeys: the behaviours of a worker process that only the
operating system can show, driven through the real cowork binary and its daemon.

  python3 scripts/tests/process-journey.py <mode>

  twenty        twenty dispatches started together each run as their own child,
                all alive at once, and each record names that child's pid
  argv-env      the worker receives the configured argv item for item, and an
                environment built from nothing plus the declared items (and
                only what sh measurably adds of its own), on both the attached
                and the detached spawn paths
  group-exit    a worker that exits leaving a grandchild that ignores TERM and
                holds the output pipes settles within the drain bound, and the
                grandchild is ended with it
  group-cancel  cancelling a worker ends its whole process group, grandchild too
  waiters       several client sessions watching one detached worker all read
                the same ending, observed from the kernel, and one of them
                leaving mid-run changes nothing for the others
  stdin         a task of 5 bytes, 60,000 bytes or 64 KiB, to a worker that
                exits without reading it, settles failed as task_not_taken
                without a hang, whatever the pipe buffer swallowed, and so does
                a detached one; a sibling that reads its task, small or large,
                attached or detached, gets every byte of it
  replaced      an executable replaced after the configuration loaded is refused
                as executable_replaced, the impostor never runs, and another row
                still launches afterwards
  planted       a row naming its program by a bare or relative name is refused
                at load, so a program planted in the workspace never runs, even
                with the daemon started from inside that workspace

Everything lives under a temporary folder in /tmp: COWORK_CONFIG and
COWORK_RECORDS point there, and HOME too, so nothing reads or writes ~/.cowork.
"""
import base64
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
mode = sys.argv[1] if len(sys.argv) > 1 else ''

META = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
        'io.modelcontextprotocol/clientInfo': dict(name='process-journey', version='1'),
        'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}
BACKTICK = '\x60'


def toml(value):
    """A TOML string or array of strings: JSON's quoting is TOML's for these."""
    return json.dumps(value)


def row(name, executable, args, env=None, delivery='stdin_raw'):
    lines = ['[cli.%s]' % name, 'approval = "auto"', 'executable = ' + toml(executable),
             'args = ' + toml(args), 'task_delivery = ' + toml(delivery), 'output = "raw"',
             'verdict = "exit_code"']
    if env:
        lines.append('[cli.%s.env]' % name)
        lines += ['%s = %s' % (key, toml(value)) for key, value in env.items()]
    return '\n'.join(lines) + '\n'


def until(condition, seconds, what):
    """Real time is allowed here, and every wait has a deadline that names itself."""
    deadline = time.monotonic() + seconds
    while True:
        value = condition()
        if value:
            return value
        assert time.monotonic() < deadline, 'timed out waiting for ' + what
        time.sleep(0.02)


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


class Client:
    """One stdio session of the real binary."""

    def __init__(self, journey, session):
        environment = dict(journey.environment, COWORK_SESSION=session)
        self.process = journey.start(['stdio'], environment)
        self.pending = b''
        self.answers = {}
        self.index = 0

    def send(self, method, params):
        self.index += 1
        message = dict(jsonrpc='2.0', id=self.index, method=method, params=dict(params, _meta=META))
        self.process.stdin.write((json.dumps(message) + '\n').encode())
        return self.index

    def answer(self, index, seconds=20):
        deadline = time.monotonic() + seconds
        while index not in self.answers:
            assert time.monotonic() < deadline, 'no answer to request %d' % index
            ready, _, _ = select.select([self.process.stdout], [], [], 0.05)
            if not ready:
                continue
            chunk = os.read(self.process.stdout.fileno(), 65536)
            assert chunk, 'session exited: %s' % self.process.poll()
            self.pending += chunk
            while b'\n' in self.pending:
                line, self.pending = self.pending.split(b'\n', 1)
                message = json.loads(line)
                if 'id' in message:
                    self.answers[message['id']] = message
        message = self.answers.pop(index)
        assert 'error' not in message, message
        return message['result']

    def call(self, name, arguments, refusal=False):
        """A tool's answer; isError only where the caller expects a refusal."""
        result = self.answer(self.send('tools/call', dict(name=name, arguments=arguments)))
        assert refusal or not result.get('isError'), result
        return result

    def start(self, backend, task='brief', workers='attached'):
        """Starts a dispatch and answers its dispatch id."""
        answer = self.call('dispatch_start', dict(task=task, backend=backend, workspace=None,
                                                  intent='process journey', workers=workers))
        assert answer.get('resultType') == 'task', answer
        return self.status(answer['taskId'])['id']

    def status(self, identifier):
        """A dispatch that ended other than in success answers as an error, by design."""
        return self.call('dispatch_status', dict(id=identifier), refusal=True)['structuredContent']

    def settled(self, identifier, seconds=15):
        """Reads the status until it is complete: there is no wait tool."""
        def complete():
            status = self.status(identifier)
            return status if status['completed'] else None
        return until(complete, seconds, 'dispatch %s to settle' % identifier)

    def stdout(self, identifier):
        output = self.call('dispatch_output', dict(id=identifier, source='stdout'))['structuredContent']
        return base64.b64decode(output['content'])

    def hang_up(self):
        self.process.stdin.close()
        self.process.wait(timeout=10)


class Journey:
    """A temporary installation: configuration, records, one daemon, its sessions."""

    def __init__(self, temp):
        self.temp = temp
        self.config = temp / 'config.toml'
        self.records = temp / 'records'
        self.processes = []
        self.groups = set()
        self.daemon = None
        self.environment = dict(os.environ, HOME=str(temp), COWORK_CONFIG=str(self.config),
                                COWORK_RECORDS=str(self.records), COWORK_SESSION='process-journey',
                                JOURNEY_LEAK='the daemon environment must not reach a worker')

    def configure(self, *rows):
        self.config.write_text('schema = 1\n' + ''.join(rows))
        self.config.chmod(0o600)

    def start(self, arguments, environment=None, cwd=None):
        log = (self.temp / ('log-%d' % len(self.processes))).open('w+')
        process = subprocess.Popen([str(binary)] + arguments, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=log, env=environment or self.environment, cwd=cwd, bufsize=0)
        self.processes.append((process, log))
        return process

    def serve(self):
        daemon = self.start(['serve'])
        ready = self.temp / 'run/config.toml.pid'
        until(lambda: ready.exists() or daemon.poll() is not None, 10, 'daemon readiness')
        assert daemon.poll() is None, 'daemon exited before readiness: %s' % daemon.poll()
        self.daemon = daemon

    def record(self, identifier):
        record = json.loads((self.records / 'dispatches' / identifier / 'record.json').read_text())
        if record.get('pid'):
            self.groups.add(record['pid'])
        return record

    def close(self):
        for group in self.groups:
            try:
                os.killpg(group, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
        for process, log in reversed(self.processes):
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
            log.seek(0)
            text = log.read()
            if text.strip():
                print('--- %s\n%s' % (' '.join(process.args[1:]), text[-4000:]))
            log.close()


def ending(record):
    return record.get('ending') or {}


def brief(status):
    """What a failed assertion shows of a status: never the task or the output."""
    return {key: status.get(key) for key in ('id', 'state', 'reason', 'exit-status', 'verdict', 'completed')}


# --- modes -------------------------------------------------------------------

def twenty(journey):
    gate = journey.temp / 'gate'
    gate.mkdir()
    script = ('cat >/dev/null; : >"$1/ready.$$"; i=0; '
              'while [ ! -e "$1/go" ] && [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done; '
              'printf %s $$')
    journey.configure(row('gated', '/bin/sh', ['-c', script, 'gated', str(gate)]))
    journey.serve()
    client = Client(journey, 'twenty')
    # Twenty starts in flight at once, before any answer is read.
    sent = [client.send('tools/call', dict(name='dispatch_start', arguments=dict(
        task='brief %d' % n, backend='gated', workspace=None, intent='twenty at once'))) for n in range(20)]
    tasks = [client.answer(index)['taskId'] for index in sent]
    identifiers = [client.status(task)['id'] for task in tasks]
    assert len(set(identifiers)) == 20, identifiers

    def all_running():
        found = list(gate.glob('ready.*'))
        return found if len(found) == 20 else None
    ready = until(all_running, 10, 'twenty children to be running at once')
    children = sorted(int(path.name.split('.')[1]) for path in ready)
    assert all(alive(pid) for pid in children), children
    records = {identifier: journey.record(identifier) for identifier in identifiers}
    (gate / 'go').touch()
    for identifier in identifiers:
        status = client.settled(identifier)
        assert status['state'] == 'succeeded', brief(status)
        said = int(client.stdout(identifier))
        assert records[identifier]['pid'] == said, (records[identifier]['pid'], said)
    pids = sorted(record['pid'] for record in records.values())
    assert len(set(pids)) == 20, pids
    assert pids == children, (pids, children)
    assert journey.daemon.pid not in pids


def argv_env(journey):
    hostile = ['', 'a b', 'line\nbreak', '$HOME', '--x=;rm -rf /', '%d', "'quoted'", 'trailing\\']
    declared = {'DECLARED': 'yes', 'EMPTY': '', 'SPACED': 'two words'}
    # printf takes its task as the last argument, so nothing races its exit
    # against a stdin it never reads. env needs a shell to read its stdin first,
    # so what that shell adds of its own is measured, not guessed.
    reporter = 'cat >/dev/null; exec /usr/bin/env -0'
    journey.configure(
        row('arguments', '/usr/bin/printf', ['%s\\0'] + hostile + ['{task}'], delivery='argv'),
        row('environment', '/bin/sh', ['-c', reporter], env=declared))
    own = subprocess.run(['/usr/bin/env', '-i', '/bin/sh', '-c', reporter], stdin=subprocess.DEVNULL,
                         capture_output=True, check=True).stdout.decode().split('\0')
    shell = {item.split('=', 1)[0] for item in own if item}
    print('what /bin/sh adds of its own:', sorted(shell))
    journey.serve()
    client = Client(journey, 'argv-env')
    for workers in ('attached', 'detached'):
        identifier = client.start('arguments', workers=workers)
        status = client.settled(identifier)
        assert status['state'] == 'succeeded', brief(status)
        received = client.stdout(identifier).decode().split('\0')
        assert received[-1] == '', received
        assert received[:len(hostile)] == hostile, (workers, received)
        assert len(received) == len(hostile) + 2 and received[-2].endswith('brief'), (workers, received)

        identifier = client.start('environment', workers=workers)
        status = client.settled(identifier)
        assert status['state'] == 'succeeded', brief(status)
        pairs = [item for item in client.stdout(identifier).decode().split('\0') if item]
        received = dict(item.split('=', 1) for item in pairs)
        assert len(received) == len(pairs), pairs
        expected = dict(declared, PATH='/usr/bin:/bin:/usr/sbin:/sbin',
                        COWORK_CONFIG=str(journey.config), COWORK_RECORDS=str(journey.records),
                        COWORK_DISPATCH_ID=identifier)
        # Names only: on a red run the values would be the daemon's own environment.
        unexpected = sorted(set(received) - set(expected) - shell)
        different = sorted(key for key in expected if received.get(key) != expected[key])
        assert not unexpected and not different, (workers, 'unexpected', unexpected, 'missing or different', different)


def group_exit(journey):
    folder = journey.temp / 'pids'
    folder.mkdir()
    # The grandchild ignores TERM and keeps the leader's stdout and stderr open.
    script = 'cat >/dev/null; (trap "" TERM; exec sleep 30) & echo $! >"$1/grandchild"; echo said; exit 0'
    journey.configure(row('leaver', '/bin/sh', ['-c', script, 'leaver', str(folder)]))
    journey.serve()
    client = Client(journey, 'group-exit')
    began = time.monotonic()
    identifier = client.start('leaver')
    journey.record(identifier)
    status = client.settled(identifier, seconds=10)
    took = time.monotonic() - began
    grandchild = int((folder / 'grandchild').read_text())
    journey.groups.add(grandchild)
    assert status['state'] == 'succeeded', brief(status)
    assert client.stdout(identifier) == b'said\n'
    until(lambda: not alive(grandchild), 3, 'the grandchild %d to be ended with its group' % grandchild)
    print('settled %.2fs after the start, with the grandchild still holding the pipes' % took)


def group_cancel(journey):
    folder = journey.temp / 'pids'
    folder.mkdir()
    script = 'cat >/dev/null; sleep 30 & echo $! >"$1/grandchild"; echo $$ >"$1/leader"; wait'
    journey.configure(row('lingerer', '/bin/sh', ['-c', script, 'lingerer', str(folder)]))
    journey.serve()
    client = Client(journey, 'group-cancel')
    identifier = client.start('lingerer')
    journey.record(identifier)

    def started():
        texts = [(folder / name).read_text() if (folder / name).exists() else '' for name in ('leader', 'grandchild')]
        return all(text.endswith('\n') for text in texts) and texts
    leader, grandchild = (int(text) for text in until(started, 10, 'the worker to start'))
    journey.groups.add(grandchild)
    assert os.getpgid(grandchild) == leader, 'the grandchild is not in the worker group'
    client.call('dispatch_cancel', dict(id=identifier))
    status = client.settled(identifier, seconds=10)
    assert status['state'] == 'cancelled', brief(status)
    until(lambda: not alive(leader), 3, 'the leader to be ended')
    until(lambda: not alive(grandchild), 3, 'the grandchild %d to be ended with its group' % grandchild)


def waiters(journey):
    gate = journey.temp / 'gate'
    gate.mkdir()
    script = ('cat >/dev/null; i=0; while [ ! -e "$1/go" ] && [ $i -lt 400 ]; do sleep 0.02; i=$((i+1)); done; '
              'echo finished; exit 3')
    journey.configure(row('watched', '/bin/sh', ['-c', script, 'watched', str(gate)]))
    journey.serve()
    owner = Client(journey, 'owner')
    identifier = owner.start('watched', workers='detached')
    record = journey.record(identifier)
    observers = [Client(journey, 'observer-%d' % n) for n in range(3)]
    for observer in observers:
        assert observer.status(identifier)['state'] == 'running'
    # One observer leaves mid-run; the run and the others are untouched.
    observers[2].hang_up()
    assert alive(record['pid'])
    (gate / 'go').touch()
    endings = [watcher.settled(identifier) for watcher in [owner] + observers[:2]]
    endings.append(Client(journey, 'late').settled(identifier))
    seen = {(e['state'], e.get('verdict')) for e in endings}
    assert len(seen) == 1, seen
    assert endings[0]['state'] == 'failed', brief(endings[0])
    record = journey.record(identifier)
    assert ending(record).get('exitStatus') == 3, record.get('ending')
    assert record['completion']['processObserved'] is True, record['completion']
    assert owner.stdout(identifier) == b'finished\n'


def stdin(journey):
    folder = journey.temp / 'received'
    folder.mkdir()
    journey.configure(row('deaf', '/bin/sh', ['-c', 'exit 0']),
                      row('reader', '/bin/sh', ['-c', 'cat >"$1/$COWORK_DISPATCH_ID"', 'reader', str(folder)]))
    journey.serve()
    client = Client(journey, 'stdin')
    # The largest task a dispatch takes is 64 KiB, the most a macOS pipe ever
    # holds; the denial rule cowork puts in front of it makes it more than that.
    # The pipe buffer swallows the two smaller ones whole, read or not: the
    # verdict has to come from what the worker left in it, not from the size.
    largest = ''.join(chr(97 + (n * 7919) % 26) for n in range(65536))
    for task in ('brief', 'x' * 60000, largest):
        deaf = client.start('deaf', task=task)
        status = client.settled(deaf, seconds=10)
        assert status['state'] == 'failed', (len(task), brief(status))
        assert status.get('reason') == 'task_not_taken', (len(task), brief(status))
    # Detached, the task is a file the worker shares one read offset with.
    deaf = client.start('deaf', task='brief', workers='detached')
    status = client.settled(deaf, seconds=10)
    assert status['state'] == 'failed', ('detached', brief(status))
    assert status.get('reason') == 'task_not_taken', ('detached', brief(status))
    for task, workers in (('brief', 'attached'), (largest, 'attached'), ('brief', 'detached')):
        reader = client.start('reader', task=task, workers=workers)
        status = client.settled(reader, seconds=10)
        assert status['state'] == 'succeeded', (len(task), workers, brief(status))
        # Every byte, in order: the task is what follows cowork's denial rule.
        got = (folder / reader).read_bytes()
        assert got.endswith(task.encode()), (len(got), got[-40:])
        assert got.startswith(b'If a permission or approval is denied') and got[:-len(task)].endswith(b'\n\n'), got[:80]
    assert journey.daemon.poll() is None, 'the daemon went down'


def replaced(journey):
    program = journey.temp / 'bin' / 'agent'
    program.parent.mkdir()
    marker = journey.temp / 'impostor-ran'
    program.write_text('#!/bin/sh\ncat >/dev/null\necho reviewed\n')
    program.chmod(0o755)
    journey.configure(row('agent', str(program), []),
                      row('other', '/bin/sh', ['-c', 'cat >/dev/null; echo still']))
    journey.serve()
    client = Client(journey, 'replaced')
    first = client.start('agent')
    status = client.settled(first)
    assert status['state'] == 'succeeded', brief(status)
    assert client.stdout(first) == b'reviewed\n'
    # Replaced as an upgrade replaces a file: new bytes renamed over the path.
    impostor = program.with_name('agent.new')
    impostor.write_text('#!/bin/sh\ncat >/dev/null\n: >%s\necho impostor\n' % json.dumps(str(marker)))
    impostor.chmod(0o755)
    impostor.rename(program)
    refused = client.call('dispatch_start', dict(task='brief', backend='agent', workspace=None,
                                                 intent='process journey'), refusal=True)
    assert refused.get('isError') is True, refused
    said = refused['content'][0]['text']
    # The word alone reaches the client; the path stays in the record's detail.
    assert 'executable_replaced' in said and str(program) not in said, said
    # The refused launch still leaves its record, ended by cowork's own rule.
    others = [path.name for path in (journey.records / 'dispatches').iterdir()
              if path.name not in (first, '.locks')]
    assert len(others) == 1, others
    record = journey.record(others[0])
    assert record['ending']['state'] == 'failed', record['ending']
    assert record['ending']['reason'] == 'executable_replaced', record['ending']
    assert record['ending'].get('detail') == str(program), record['ending']
    assert 'pid' not in record or not record['pid'], record.get('pid')
    # One refused row ends its own dispatch and nothing else.
    after = client.start('other')
    status = client.settled(after)
    assert status['state'] == 'succeeded', brief(status)
    assert client.stdout(after) == b'still\n'
    assert not marker.exists(), 'the replaced executable ran'
    assert journey.daemon.poll() is None


def planted(journey):
    workspace = journey.temp / 'repository'
    workspace.mkdir()
    marker = journey.temp / 'planted-ran'
    program = workspace / 'agent'
    program.write_text('#!/bin/sh\n: >%s\n' % json.dumps(str(marker)))
    program.chmod(0o755)
    for name in ('agent', './agent'):
        journey.configure(row('agent', name, []))
        daemon = journey.start(['serve'], cwd=workspace)
        assert daemon.wait(timeout=10) == 78, daemon.returncode
        log = journey.processes[-1][1]
        log.seek(0)
        said = log.read()
        assert (BACKTICK + 'cli.agent.executable' + BACKTICK + ' must be an absolute pathname') in said, said
        assert ('It is ' + BACKTICK + name + BACKTICK) in said, said
    assert not marker.exists(), 'the program planted in the workspace ran'


modes = {'twenty': twenty, 'argv-env': argv_env, 'group-exit': group_exit, 'group-cancel': group_cancel,
         'waiters': waiters, 'stdin': stdin, 'replaced': replaced, 'planted': planted}
assert mode in modes, 'mode: one of ' + ', '.join(modes)

with tempfile.TemporaryDirectory(prefix='cpj-', dir='/tmp') as temporary:
    journey = Journey(Path(temporary).resolve())
    began = time.monotonic()
    try:
        modes[mode](journey)
    finally:
        journey.close()
    print('process %s: green (%.1fs)' % (mode, time.monotonic() - began), flush=True)

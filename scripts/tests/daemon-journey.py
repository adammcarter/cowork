"""Real daemon journeys: the real cowork binary, its real daemon and real workers.

One mode per behaviour no swift test proves any more, because each needs the
operating system: a signal a worker really ignores, a real records root a real
sweep trims, a configuration file really rewritten between sessions, a daemon
really killed, and a working directory the kernel really reports. Everything
lives under one temporary folder in /tmp; COWORK_CONFIG and COWORK_RECORDS
point there, so nothing reaches ~/.cowork or a daemon somebody else is running.

  python3 -I scripts/tests/daemon-journey.py <mode>

modes: escalation, stop, escalation-adopted, orphaned, retention, config, crash, adopted-status, chdir,
refused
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
import threading
import time

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'

# The worker stop's grace, hard-coded in Run.stop and AdoptedLaunch.stop. The
# journey checks the worker outlives TERM for most of it, then is gone soon after.
GRACE = 2.0

meta = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
        'io.modelcontextprotocol/clientInfo': dict(name='daemon-journey', version='1'),
        'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}


def until(condition, seconds, what):
    deadline = time.monotonic() + seconds
    while True:
        value = condition()
        if value:
            return value
        if time.monotonic() > deadline:
            raise AssertionError('timed out waiting for ' + what)
        time.sleep(.02)


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def group_alive(leader):
    try:
        os.killpg(leader, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def real(path):
    return os.path.realpath(str(path))


def cwd_of(pid):
    listed = subprocess.run(['lsof', '-a', '-p', str(pid), '-d', 'cwd', '-Fn'],
                            capture_output=True, text=True, timeout=10)
    names = [line[1:] for line in listed.stdout.splitlines() if line.startswith('n')]
    assert len(names) == 1, listed
    return names[0]


class World:
    """One temporary root: configuration, records, the daemons and clients started in it."""

    def __init__(self, temp):
        self.temp = temp
        self.config = temp / 'config.toml'
        self.records = temp / 'records'
        self.pid_file = temp / 'run/config.toml.pid'
        self.env = dict(os.environ, COWORK_CONFIG=str(self.config), COWORK_RECORDS=str(self.records),
                        COWORK_SESSION='daemon-journey')
        self.processes = []
        self.workers = set()
        self.index = 0

    def write_config(self, text):
        # Rewritten in place and kept owner-only: an untrusted file would be
        # refused and the last good one served, which would look like no re-read.
        self.config.write_text(text)
        self.config.chmod(0o600)

    def launch(self, extra, **options):
        stderr = (self.temp / ('stderr-' + str(len(self.processes)))).open('w+')
        process = subprocess.Popen([str(binary)] + list(extra), stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=stderr, env=self.env, bufsize=0,
                                   **options)
        self.processes.append((process, stderr))
        return process

    def serve(self):
        old = self.pid_file.read_text() if self.pid_file.exists() else None
        daemon = self.launch(['serve'])
        until(lambda: self.pid_file.exists() and self.pid_file.read_text() != old
              or daemon.poll() is not None, 10, 'daemon readiness')
        assert daemon.poll() is None, 'daemon exited before readiness'
        return daemon

    def hang_up(self, *clients):
        """Ends sessions first, so none reconnects and starts a daemon of its own."""
        for client in clients:
            client.stdin.close()
            client.wait(timeout=10)

    def crash(self, daemon, *clients):
        """SIGKILLs a daemon. Its clients are frozen first and killed after, so none
        hangs up (which would end its attached workers) or starts a daemon of its own."""
        for client in clients:
            client.send_signal(signal.SIGSTOP)
        daemon.kill()
        daemon.wait(timeout=10)
        for client in clients:
            client.kill()
            client.wait(timeout=10)

    def serving(self):
        return int(self.pid_file.read_text())

    def stop(self):
        stopped = subprocess.run([str(binary), 'stop'], env=self.env, capture_output=True, timeout=15)
        assert stopped.returncode == 0, stopped
        return stopped

    def request(self, process, method, params, refusal=False):
        self.index += 1
        index = self.index
        process.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method,
                                             params=dict(params, _meta=meta))) + '\n').encode())
        pending = b''
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if not select.select([process.stdout], [], [], .1)[0]:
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
                    # A dispatch that ended cancelled is told as an error result, and that is the answer.
                    assert refusal or not answer.get('result', {}).get('isError'), answer
                    print(method, json.dumps(answer)[:600], flush=True)
                    return answer['result']
        raise AssertionError('response timeout: ' + method)

    def call(self, process, name, arguments, refusal=False):
        return self.request(process, 'tools/call', dict(name=name, arguments=arguments),
                            refusal)['structuredContent']

    def meanwhile(self, process, name, arguments):
        """Calls a tool on a thread, for an answer that only comes once the stop is over."""
        answer = {}
        thread = threading.Thread(target=lambda: answer.update(self.call(process, name, arguments, True)))
        thread.start()
        return lambda: (thread.join(timeout=15), answer)[1]

    def client(self, **options):
        client = self.launch(['stdio'], **options)
        self.request(client, 'tools/list', {})
        return client

    def start(self, client, backend, workers='attached', task='brief'):
        answer = self.request(client, 'tools/call', dict(name='dispatch_start', arguments=dict(
            task=task, backend=backend, workspace=None, workers=workers, intent='daemon journey')))
        assert answer.get('resultType') == 'task', answer
        return self.call(client, 'dispatch_status', dict(id=answer['taskId']))['id']

    def record(self, identifier):
        return json.loads((self.records / 'dispatches' / identifier / 'record.json').read_text())

    def worker(self, identifier):
        pid = until(lambda: self.record(identifier).get('pid'), 10, 'a worker pid in the record')
        self.workers.add(pid)
        return pid

    def finished(self, client, identifier, seconds=10):
        return until(lambda: (lambda s: s if s['completed'] else None)(
            self.call(client, 'dispatch_status', dict(id=identifier), True)), seconds, identifier + ' to complete')

    def output(self, client, identifier, source='stdout'):
        return self.call(client, 'dispatch_output', dict(id=identifier, source=source))

    def text(self, client, identifier):
        return base64.b64decode(self.output(client, identifier)['content'] or '').decode()

    def close(self):
        for worker in self.workers:
            for kill in (os.killpg, os.kill):
                try:
                    kill(worker, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
        # Clients first, so none can start a daemon after its own is gone.
        for process, _ in reversed(self.processes):
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
        # A daemon a client started for itself is no child of ours; this
        # folder in its arguments says it is ours to end.
        for pid in self.leftovers():
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        for _, log in self.processes:
            log.seek(0)
            print(log.read())
            log.close()
        try:
            until(lambda: not self.leftovers(), 5, 'nothing from this run to be left')
        except AssertionError:
            raise AssertionError('left running: %s' % self.leftovers())

    def leftovers(self):
        """Every process naming this run's folder, the workers' own groups among them."""
        listed = subprocess.run(['ps', '-axo', 'pid=,command='], capture_output=True, text=True)
        found = []
        for line in listed.stdout.splitlines():
            pid, _, command = line.strip().partition(' ')
            if str(self.temp) in command and int(pid) != os.getpid():
                found.append(int(pid))
        return found


def stubborn(world):
    """A worker that ignores TERM, and says so by touching a file once it does. The first
    TERM that reaches it touches another, so the grace is timed from the TERM itself, not
    from whatever the journey did before it (a successor starting up, say, which on a
    slow machine takes seconds of its own)."""
    return '''schema = 1
[cli.stubborn]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "trap '[ -e %s/termed-$$ ] || touch %s/termed-$$' TERM; touch %s/ignoring-$$; n=0; while [ $n -lt 2 ]; do /bin/sleep 15 & wait $!; n=$((n+1)); done"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % (world.temp, world.temp, world.temp)


def ignoring(world, pid):
    until(lambda: (world.temp / ('ignoring-%d' % pid)).exists(), 10, 'the worker to ignore TERM')


def killed_after_grace(world, leader):
    """The group outlives TERM for most of the grace, then is gone soon after it, both
    counted from the moment TERM reached the worker (the file's time, the wall clock)."""
    termed_file = world.temp / ('termed-%d' % leader)
    until(termed_file.exists, 15, 'TERM to reach the worker')
    termed = termed_file.stat().st_mtime
    while time.time() < termed + GRACE * .75 and group_alive(leader):
        time.sleep(.02)
    assert group_alive(leader), 'the worker went %.2fs into the grace: TERM was not ignored' % (
        time.time() - termed)
    until(lambda: not group_alive(leader), GRACE + 3, 'KILL after the grace')
    elapsed = time.time() - termed
    assert GRACE * .75 <= elapsed <= GRACE + 3, elapsed
    return elapsed


def escalation(world):
    """A worker ignoring TERM is KILLed after the grace when it is cancelled."""
    world.write_config(stubborn(world))
    world.serve()
    client = world.client()
    cancelled = world.start(client, 'stubborn')
    pid = world.worker(cancelled)
    ignoring(world, pid)
    answer = world.meanwhile(client, 'dispatch_cancel', dict(id=cancelled))
    print('cancel killed the group %.2fs after TERM' % killed_after_grace(world, pid), flush=True)
    assert answer()['state'] == 'cancelled'
    status = world.finished(client, cancelled)
    assert status['state'] == 'cancelled', status


def stop(world):
    """A worker ignoring TERM is KILLed after the grace when its daemon is stopped."""
    world.write_config(stubborn(world))
    daemon = world.serve()
    client = world.client()
    stopped = world.start(client, 'stubborn')
    pid = world.worker(stopped)
    ignoring(world, pid)
    world.hang_up(client)
    stopper = subprocess.Popen([str(binary), 'stop'], env=world.env, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT)
    print('stop killed the group %.2fs after TERM' % killed_after_grace(world, pid), flush=True)
    assert stopper.wait(timeout=10) == 0, stopper.stdout.read()
    daemon.wait(timeout=10)
    record = world.record(stopped)
    assert record.get('completion'), record
    assert record['ending']['state'] == 'cancelled', record


def escalation_adopted(world):
    """A detached worker ignoring TERM, adopted across a crash, is KILLed after the grace on cancel."""
    world.write_config(stubborn(world))
    first = world.serve()
    client = world.client()
    identifier = world.start(client, 'stubborn', workers='detached')
    pid = world.worker(identifier)
    ignoring(world, pid)
    world.crash(first, client)
    assert alive(pid), 'the detached worker died with its daemon'
    world.serve()
    successor = world.client()
    answer = world.meanwhile(successor, 'dispatch_cancel', dict(id=identifier))
    print('adopted cancel killed the group %.2fs after TERM' % killed_after_grace(world, pid), flush=True)
    assert answer()['state'] == 'cancelled'
    status = world.finished(successor, identifier)
    assert status['state'] == 'cancelled', status


def orphaned(world):
    """An attached worker whose daemon died is stopped by the next one at once: its pipe has
    no reader any more. TERM, the grace, then KILL; it ends orphaned with no answer."""
    world.write_config(stubborn(world))
    first = world.serve()
    client = world.client()
    identifier = world.start(client, 'stubborn')
    pid = world.worker(identifier)
    ignoring(world, pid)
    world.crash(first, client)
    assert alive(pid), 'the attached worker died with its daemon'
    world.serve()
    print('the orphan was KILLed %.2fs after the successor TERMed it' % killed_after_grace(world, pid),
          flush=True)
    status = world.finished(world.client(), identifier)
    record = world.record(identifier)
    print('orphan ended', json.dumps(record.get('ending'))[:400], flush=True)
    assert status['state'] == 'orphaned', status
    assert record['ending']['state'] == 'orphaned', record
    assert record['ending'].get('reason') == 'worker.orphaned', record
    assert not record['ending'].get('answer'), record
    assert record.get('completion'), record


def retention(world):
    """Configured ceilings trim a real worker's output; the age rule runs at a seal and at startup."""
    world.write_config('''schema = 1
[retention]
ttl_seconds = 1
live_bytes_per_source = 4
[cli.ten]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "cat >/dev/null; printf 0123456789"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''')
    world.serve()
    client = world.client()
    old = world.start(client, 'ten')
    world.finished(client, old)
    page = world.output(client, old)
    assert base64.b64decode(page['content']).decode() == '6789', page
    assert page['dropped-bytes'] == 6 and page['offset'] == 6, page
    assert page['availability'] == 'truncated' and page['sealed'], page

    # Past the age, a later seal takes the old transcript and keeps its own.
    time.sleep(1.5)
    fresh = world.start(client, 'ten')
    world.finished(client, fresh)
    swept = world.output(client, old)
    assert swept['availability'] != 'available' and swept['purge-reason'], swept
    kept = world.output(client, fresh)
    assert kept['availability'] == 'truncated' and kept['content'], kept
    assert (world.records / 'dispatches' / old / 'record.json').exists(), 'the sweep took a record'

    # Nothing seals again; a daemon starting after the age takes what is left.
    world.hang_up(client)
    world.stop()
    time.sleep(1.5)
    assert (world.records / 'dispatches' / fresh / 'stdout.log').exists(), 'swept while nothing ran'
    world.serve()
    swept = world.output(world.client(), fresh)
    assert swept['availability'] != 'available' and swept['purge-reason'], swept


def config(world):
    """The file is re-read for every session; a broken edit leaves the last good one, and says so."""
    def backend(word):
        return '''schema = 1
[cli.say]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "cat >/dev/null; printf %s"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % word

    def said(client):
        identifier = world.start(client, 'say')
        world.finished(client, identifier)
        said.last = identifier
        return world.text(client, identifier)

    stale = {'state': 'stale', 'applies-on': 'reconnect', 'notice': 'configuration.changed_since_attach'}

    def noted(client, identifier):
        """The configuration note on a status and on a list, which must agree."""
        status = world.call(client, 'dispatch_status', dict(id=identifier)).get('configuration')
        listed = world.call(client, 'dispatch_list', dict(scope='global')).get('configuration')
        assert status == listed, (status, listed)
        return status

    def stderr_of(client):
        log = next(log for process, log in world.processes if process is client)
        log.seek(0)
        return log.read()

    world.write_config(backend('one'))
    daemon = world.serve()
    first = world.client()
    assert said(first) == 'one'
    first_dispatch = said.last
    assert noted(first, first_dispatch) is None, 'an untouched file earned a note'
    world.write_config(backend('two'))
    second = world.client()
    assert said(second) == 'two', 'the edit did not reach the next session'
    assert noted(second, said.last) is None, 'a session attached after the edit was told it is stale'
    assert said(first) == 'one', 'the edit reached a session already attached'
    # The session attached before the edit is told, on every answer, and once on its stderr.
    assert noted(first, first_dispatch) == stale, 'the session attached before the edit was not told'
    assert noted(first, said.last) == stale
    told = stderr_of(first).count('configuration.changed_since_attach')
    assert told == 1, 'the notice was said %d times' % told

    world.write_config('schema = 1\n[cli.say\n')
    broken = world.client()
    assert said(broken) == 'two', 'a file that will not load replaced the last good one'
    broken_dispatch = said.last
    assert noted(broken, broken_dispatch) is None, 'a file that will not load earned a stale note'
    _, log = world.processes[-1]
    log.seek(0)
    note = log.read()
    assert 'configuration.unloadable' in note and 'serving the last configuration that loaded' in note, \
        'the session was not told the file would not load: ' + note
    assert str(world.config) not in note, 'the note names the file: ' + note
    # Which file, and what is wrong with it, are the daemon's own stderr's.
    daemon_log = next(log for process, log in world.processes if process is daemon)
    daemon_log.seek(0)
    logged = daemon_log.read()
    assert 'configuration.unloadable' in logged and str(world.config) in logged, logged

    world.write_config(backend('three'))
    assert said(world.client()) == 'three', 'the mended file did not reach the next session'
    assert noted(broken, broken_dispatch) == stale, 'the session under the last good was not told of the mend'


def crash(world):
    """Daemons that die are reconciled by the next; an attached worker they leave is stopped
    by the next at once, and a clean stop leaves nothing running."""
    world.write_config('''schema = 1
[cli.long]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "exec /bin/sleep 30"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
[cli.short]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "i=0; while [ ! -e %s/short-go ] && [ $i -lt 1500 ]; do /bin/sleep 0.02; i=$((i+1)); done"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % world.temp)
    first = world.serve()
    client = world.client()
    long = world.start(client, 'long')
    short = world.start(client, 'short')
    long_pid, short_pid = world.worker(long), world.worker(short)
    world.crash(first, client)
    for identifier in (long, short):
        assert not world.record(identifier).get('completion'), 'a dead daemon completed ' + identifier
    # The short worker ends when told, now that nobody owns it: a fixed life of its own
    # could run out before the crash on a slow machine, and its daemon would settle it.
    assert alive(short_pid), 'the short worker ended before its daemon died'
    (world.temp / 'short-go').touch()
    until(lambda: not alive(short_pid), 5, 'the short worker to end while nobody owns it')
    assert alive(long_pid), 'the long worker died with its daemon'

    # Two more take over and die too. The long worker is attached: its pipe went with
    # the first daemon, so whichever takes it on first stops it at once. One killed
    # before its TERM went out leaves that to the next, so the check is made once a
    # successor stays: by then one of them must have stopped it.
    for _ in range(2):
        world.crash(world.serve(), world.client())

    world.serve()
    successor = world.client()
    until(lambda: not group_alive(long_pid), GRACE + 3, 'a successor to stop the orphaned long worker')
    status = world.finished(successor, short)
    print('the short worker, ended while nobody owned it, reads', status['state'], flush=True)
    assert status['state'] in ('succeeded', 'lost'), status
    status = world.finished(successor, long)
    print('the long worker, stopped as an orphan, reads', status['state'], flush=True)
    # Orphaned when the daemon that stopped it lived to settle it; a later one that
    # found it gone keeps that chosen ending, or calls it lost if none was written yet.
    assert status['state'] in ('orphaned', 'lost'), status
    world.hang_up(successor)
    world.stop()
    for directory in (world.records / 'dispatches').glob('d_*'):
        record = json.loads((directory / 'record.json').read_text())
        assert record.get('completion'), 'still owed an ending: ' + directory.name


def adopted_status(world):
    """A detached worker that exits 3 while a successor owns it: the status the
    kernel hands the successor, not a reap of its own, reaches the ending.

    The worker exits when told, not after a guessed interval: it must outlive
    the first daemon and still be running when the successor adopts it, and a
    loaded runner took longer than the second and a half it used to sleep, so
    it was gone before anyone owned it and was rightly called lost. Bounded,
    so a journey that dies first leaves nothing waiting for long."""
    exit_now = world.temp / 'exit-now'
    world.write_config('''schema = 1
[cli.three]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "i=0; while [ ! -e %s ] && [ $i -lt 1200 ]; do /bin/sleep 0.05; i=$((i+1)); done; exit 3"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % exit_now)
    first = world.serve()
    client = world.client()
    identifier = world.start(client, 'three', workers='detached')
    pid = world.worker(identifier)
    world.crash(first, client)
    assert alive(pid), 'the detached worker died with its daemon'
    world.serve()
    # A session attaches only after the successor has adopted what it found,
    # so from here the worker is the successor's, and may end.
    successor = world.client()
    assert alive(pid), 'the detached worker ended before the successor adopted it'
    exit_now.touch()
    status = world.finished(successor, identifier)
    record = world.record(identifier)
    print('adopted worker ended', json.dumps(status)[:400], json.dumps(record.get('ending'))[:400], flush=True)
    assert status['state'] == 'failed', status
    assert record['completion']['processObserved'], record
    assert record['ending'].get('exitStatus') == 3, record


def chdir(world):
    """The daemon a shim starts leaves the shim's directory and session, and outlives its hang-up.

    Each check is collected rather than asserted at once, so a run that breaks
    one says which of the three promises it broke, and every other one too."""
    world.write_config('''schema = 1
[cli.wait]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "cat >/dev/null; touch %s/working; while [ ! -e %s/release ]; do /bin/sleep 0.05; done; printf done"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''' % (world.temp, world.temp))
    broken = []
    start = world.temp / 'terminal'
    start.mkdir()
    # The shim stands in for a terminal: a session of its own, in a directory of its own.
    shim = world.client(cwd=str(start), start_new_session=True)
    terminal = os.getsid(shim.pid)
    daemon = world.serving()
    assert daemon != shim.pid
    if os.getsid(daemon) != daemon or os.getsid(daemon) == terminal:
        broken.append('the daemon has no session of its own')
    print('shim session', terminal, 'daemon session', os.getsid(daemon), 'daemon group',
          os.getpgid(daemon), flush=True)
    here = cwd_of(daemon)
    print('daemon cwd', here, 'started in', real(start), flush=True)
    if here == real(start):
        broken.append('the daemon kept the directory it was started in')
    identifier = world.start(shim, 'wait', workers='detached')
    worker = world.worker(identifier)
    until(lambda: (world.temp / 'working').exists(), 10, 'the worker to start')
    if os.getsid(worker) == terminal:
        broken.append("the worker is in the terminal's session")
    # A worker with no workspace runs where its session says it stands, by design
    # (SessionStamp's fallback): that is the session's choice, not the daemon's.
    print('worker cwd', cwd_of(worker), flush=True)

    # The terminal closes: its whole session is hung up, and the directory removed.
    os.killpg(shim.pid, signal.SIGHUP)
    shim.wait(timeout=10)
    start.rmdir()
    time.sleep(.2)
    if not (alive(daemon) and alive(worker)):
        broken.append('the hang-up took the daemon or its worker')
    assert not broken, '; '.join(broken)
    (world.temp / 'release').touch()
    later = world.launch(['stdio'], cwd=str(world.temp))
    world.request(later, 'tools/list', {})
    assert world.serving() == daemon, 'a different daemon is serving'
    status = world.finished(later, identifier)
    assert status['state'] == 'succeeded', status
    assert world.text(later, identifier) == 'done'


def refused(world):
    """A daemon refused at start, and one stopped cleanly, leave no pid file and no socket behind."""
    socket = world.temp / 'run/config.toml.sock'

    def status():
        said = subprocess.run([str(binary), 'status'], env=world.env, capture_output=True, text=True, timeout=15)
        assert said.returncode == 0, said
        return said.stdout.strip()

    def leftovers():
        return [str(path) for path in (world.pid_file, socket) if path.exists()]

    world.write_config('schema = 1\n[cli.say\n')
    refused = world.launch(['serve'])
    assert refused.wait(timeout=15) == 78, 'a file that will not load must refuse the start with 78'
    _, log = world.processes[-1]
    log.seek(0)
    said = log.read()
    assert str(world.config) in said, 'the refusal did not name the file: ' + said
    assert not leftovers(), 'a refused start left ' + ', '.join(leftovers())
    assert (world.temp / 'run/config.toml.lock').exists(), 'the lock file must stay: unlinking it splits exclusion'
    assert status().splitlines()[0] == 'cowork: not running', status()

    world.write_config('''schema = 1
[cli.say]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "printf one"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
''')
    daemon = world.serve()
    assert world.serving() == daemon.pid, 'the mended start did not write its own pid'
    assert status().splitlines()[0] == 'cowork: running (pid %d)' % daemon.pid, status()
    world.stop()
    assert daemon.wait(timeout=10) == 0
    assert not leftovers(), 'a clean stop left ' + ', '.join(leftovers())
    assert (world.temp / 'run/config.toml.lock').exists(), 'the lock file must stay: unlinking it splits exclusion'
    assert status().splitlines()[0] == 'cowork: not running', status()


modes = {'escalation': escalation, 'stop': stop, 'escalation-adopted': escalation_adopted, 'retention': retention,
         'config': config, 'crash': crash, 'orphaned': orphaned, 'adopted-status': adopted_status, 'chdir': chdir,
         'refused': refused}

if len(sys.argv) != 2 or sys.argv[1] not in modes:
    sys.exit('usage: daemon-journey.py ' + '|'.join(modes))
mode = sys.argv[1]
began = time.monotonic()
with tempfile.TemporaryDirectory(prefix='dj-', dir='/tmp') as temporary:
    world = World(Path(temporary))
    try:
        modes[mode](world)
        print('%s: green (%.1fs)' % (mode, time.monotonic() - began), flush=True)
    finally:
        world.close()

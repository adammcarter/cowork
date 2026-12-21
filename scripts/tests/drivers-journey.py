"""Real-OS journey for the conversation drivers.

The built cowork, through its own daemon, drives a real worker program (a small
python3 script written into a temporary folder) over real stdio, as a client
would: one mode per driver.

  journal  cowork-session-v1: framed turns on held stdin; only a sealed journal
           entry carrying the dispatch's token ends a turn; the token is
           redacted from everything kept.
  acp      ACP v1: initialize, session/new, then correlated session/prompt
           responses; a stray response with another id never ends a turn, and a
           permission request is answered cancelled.
  closed   ACP again, with a worker that answers its first turn, then closes its
           stdin and stays alive: the reply to it fails at once as a broken
           pipe, not at the turn's deadline.
  resume   resume-per-turn: each reply spawns a fresh process with the resume
           arguments and the continuation the previous turn reported.

Every mode answers two turns, finishes, and checks the dispatch succeeded.
Configuration, records and daemon state live under /tmp; nothing here reads or
writes ~/.cowork.
"""
import base64
import json
import os
from pathlib import Path
import select
import signal
import stat
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[2]
candidates = [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork']
binary = next((p.resolve() for p in candidates if p.exists()), None)
assert binary, 'build the cowork product first'
mode = sys.argv[1]
assert mode in ('journal', 'acp', 'resume', 'closed'), mode

FIRST = 'first 雪\nline'
SECOND = '雪\nnext'
THIRD = 'third ✓'
# Cowork's own denial rule, which every route puts ahead of a first brief. The
# ACP row declares the revision cowork serves, so it is handed the talk-back
# server and the rule names tell_parent.
RULE = ('If a permission or approval is denied, report it with tell_parent and stop; '
        'never work around it.')

# Each worker logs what it was handed to sys.argv[1], one JSON object a line.
JOURNAL_WORKER = r'''
import json, os, sys
log = open(sys.argv[1], 'a')
token = os.environ['COWORK_DECLARE_TOKEN']
path = os.environ['COWORK_TURN_PATH']
log.write(json.dumps(dict(path=path, token=token)) + '\n'); log.flush()
while True:
    line = sys.stdin.buffer.readline()
    if not line:
        break
    frame = json.loads(line)
    log.write(json.dumps(dict(frame=frame)) + '\n'); log.flush()
    turn = frame['turn']
    # Said on stdout: the answer, the token (which must be redacted), and a
    # result line that must not end the turn on its own.
    sys.stdout.write('answer %d: %s token=%s\n' % (turn, frame['message'], token))
    sys.stdout.write(json.dumps(dict(type='result', subtype='success', is_error=False)) + '\n')
    sys.stdout.flush()
    with open(path, 'a') as journal:
        # Not seals: another token, and a turn not yet asked for.
        journal.write(json.dumps(dict(turn=turn, outcome='failed', token='not-' + token)) + '\n')
        journal.write(json.dumps(dict(turn=turn + 1, outcome='failed', token=token)) + '\n')
        journal.write(json.dumps(dict(turn=turn, outcome='succeeded', token=token)) + '\n')
log.write(json.dumps(dict(eof=True)) + '\n'); log.flush()
'''

ACP_WORKER = r'''
import json, sys
log = open(sys.argv[1], 'a')
def read():
    line = sys.stdin.buffer.readline()
    if not line:
        return None
    message = json.loads(line)
    log.write(json.dumps(dict(received=message)) + '\n'); log.flush()
    return message
def say(message):
    sys.stdout.write(json.dumps(message) + '\n'); sys.stdout.flush()
initialize = read()
assert initialize['method'] == 'initialize', initialize
say(dict(jsonrpc='2.0', id=initialize['id'], result=dict(protocolVersion=1, agentCapabilities={}, authMethods=[])))
new = read()
assert new['method'] == 'session/new', new
say(dict(jsonrpc='2.0', id=new['id'], result=dict(sessionId='journey-session')))
while True:
    prompt = read()
    if prompt is None:
        break
    assert prompt['method'] == 'session/prompt', prompt
    text = prompt['params']['prompt'][0]['text']
    # A permission request the client must answer cancelled before going on.
    say(dict(jsonrpc='2.0', id='permission-%d' % prompt['id'], method='session/request_permission',
             params=dict(sessionId='journey-session')))
    read()
    # A stray response under an id nobody asked: it must not end the turn.
    say(dict(jsonrpc='2.0', id=prompt['id'] + 50, result=dict(stopReason='refusal')))
    say(dict(jsonrpc='2.0', method='session/update', params=dict(sessionId='journey-session',
             update=dict(sessionUpdate='agent_message_chunk', content=dict(type='text', text='answer: ' + text)))))
    say(dict(jsonrpc='2.0', id=prompt['id'], result=dict(stopReason='end_turn')))
log.write(json.dumps(dict(eof=True)) + '\n'); log.flush()
'''

# The ACP worker, except that after its first turn it closes its stdin and
# stays alive, as a worker that has stopped listening does.
CLOSING_WORKER = r'''
import json, os, sys, time
log = open(sys.argv[1], 'a')
def read():
    line = sys.stdin.buffer.readline()
    if not line:
        return None
    message = json.loads(line)
    log.write(json.dumps(dict(received=message)) + '\n'); log.flush()
    return message
def say(message):
    sys.stdout.write(json.dumps(message) + '\n'); sys.stdout.flush()
initialize = read()
assert initialize['method'] == 'initialize', initialize
say(dict(jsonrpc='2.0', id=initialize['id'], result=dict(protocolVersion=1, agentCapabilities={}, authMethods=[])))
new = read()
assert new['method'] == 'session/new', new
say(dict(jsonrpc='2.0', id=new['id'], result=dict(sessionId='journey-session')))
while True:
    prompt = read()
    if prompt is None:
        break
    assert prompt['method'] == 'session/prompt', prompt
    text = prompt['params']['prompt'][0]['text']
    # A permission request the client must answer cancelled before going on.
    say(dict(jsonrpc='2.0', id='permission-%d' % prompt['id'], method='session/request_permission',
             params=dict(sessionId='journey-session')))
    read()
    # A stray response under an id nobody asked: it must not end the turn.
    say(dict(jsonrpc='2.0', id=prompt['id'] + 50, result=dict(stopReason='refusal')))
    say(dict(jsonrpc='2.0', method='session/update', params=dict(sessionId='journey-session',
             update=dict(sessionUpdate='agent_message_chunk', content=dict(type='text', text='answer: ' + text)))))
    say(dict(jsonrpc='2.0', id=prompt['id'], result=dict(stopReason='end_turn')))
    os.close(0)
    log.write(json.dumps(dict(closed=True)) + '\n'); log.flush()
    time.sleep(30)
    break
log.write(json.dumps(dict(eof=True)) + '\n'); log.flush()
'''

RESUME_WORKER = r'''
import json, sys
log = open(sys.argv[1], 'a')
arguments = sys.argv[2:]
log.write(json.dumps(dict(argv=arguments)) + '\n'); log.flush()
spawns = sum(1 for _ in open(sys.argv[1]))
# Each process answers its one turn and names the handle a resume must carry.
print(json.dumps(dict(type='result', result='answer %d: %s' % (spawns, arguments[0]),
                      session_id='handle-%d' % spawns)), flush=True)
'''

ROWS = {
    'journal': (JOURNAL_WORKER, '''
args = ["-I", "{worker}", "{log}"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
[cli.worker.session]
driver = "cowork-session-v1"
turn_seconds = 10
'''),
    'acp': (ACP_WORKER, '''
args = ["-I", "{worker}", "{log}"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
mcp_protocol = "2026-07-28"
[cli.worker.session]
driver = "acp"
turn_seconds = 10
'''),
    'closed': (CLOSING_WORKER, '''
args = ["-I", "{worker}", "{log}"]
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
[cli.worker.session]
driver = "acp"
turn_seconds = 10
'''),
    'resume': (RESUME_WORKER, '''
args = ["-I", "{worker}", "{log}", "{task}"]
task_delivery = "argv"
output = "stream_json_result"
verdict = "exit_code"
continuation_field = "session_id"
[cli.worker.session]
driver = "resume-per-turn"
args = ["-I", "{worker}", "{log}", "{task}"]
resume_args = ["--resume", "{resume}"]
turn_seconds = 10
'''),
}

# Every row's turn_seconds: the deadline a reply settled by anything else beats.
TURN_SECONDS = 10

meta = {'io.modelcontextprotocol/protocolVersion': '2026-07-28',
        'io.modelcontextprotocol/clientInfo': dict(name='drivers-journey', version='1'),
        'io.modelcontextprotocol/clientCapabilities': {'extensions': {'io.modelcontextprotocol/tasks': {}}}}

with tempfile.TemporaryDirectory(prefix='cdr-', dir='/tmp') as temporary:
    temp = Path(temporary)
    source, row = ROWS[mode]
    worker = temp / 'worker.py'
    worker.write_text(source)
    log = temp / 'worker.log'
    config = temp / 'config.toml'
    config.write_text('schema = 1\n[cli.worker]\napproval = "auto"\nexecutable = %s\n' % json.dumps(sys.executable)
                      + row.replace('{worker}', str(worker)).replace('{log}', str(log)))
    config.chmod(0o600)
    records = temp / 'records'
    env = dict(os.environ, COWORK_CONFIG=str(config), COWORK_RECORDS=str(records), COWORK_SESSION='drivers-journey')
    env.pop('COWORK_DISPATCH_ID', None)
    stderr = (temp / 'client.stderr').open('w+')
    client = subprocess.Popen([str(binary), 'stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=stderr, env=env, bufsize=0)
    counter = [0]
    workers = set()

    def request(method, params, tolerate=False):
        counter[0] += 1
        index = counter[0]
        client.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method,
                                            params=dict(params, _meta=meta))) + '\n').encode())
        pending = b''
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if not select.select([client.stdout], [], [], .1)[0]:
                continue
            chunk = os.read(client.stdout.fileno(), 65536)
            assert chunk, 'server exited: ' + str(client.poll())
            pending += chunk
            while b'\n' in pending:
                line, pending = pending.split(b'\n', 1)
                answer = json.loads(line)
                if answer.get('id') == index:
                    assert 'error' not in answer, answer
                    assert tolerate or not answer.get('result', {}).get('isError'), answer
                    return answer['result']
        raise AssertionError('response timeout: ' + method)

    def call(name, arguments, tolerate=False):
        # A tolerant read is the status of a dispatch that may have failed.
        answer = request('tools/call', dict(name=name, arguments=arguments), tolerate)
        if answer.get('resultType') == 'task':
            deadline = time.monotonic() + 8
            while True:
                read = request('tasks/get', dict(taskId=answer['taskId']))
                if read['status'] != 'working':
                    assert read['status'] == 'completed' and not read['result'].get('isError'), read
                    return read['result']['structuredContent']
                assert time.monotonic() < deadline, 'task never settled: ' + name
                time.sleep(.02)
        return answer['structuredContent']

    def status_until(identifier, test, what, ending=False):
        # Real time is the journey's to spend: read the status until it says so.
        deadline = time.monotonic() + 8
        while True:
            status = call('dispatch_status', dict(id=identifier), tolerate=True)
            if 'pid' in status:
                workers.add(status['pid'])
            if test(status):
                return status
            # A dispatch that ended early will never get there: say so now.
            assert ending or not status['completed'], 'ended before ' + what + ': ' + json.dumps(status)
            assert time.monotonic() < deadline, 'never ' + what + ': ' + json.dumps(status)
            time.sleep(.02)

    def step(what):
        print('%6.2fs %s' % (time.monotonic() - started, what), flush=True)

    def awaiting(turn):
        return lambda status: (status.get('conversation') or {}).get('phase') == 'awaiting' \
            and status['conversation'].get('turn') == turn

    def worker_log():
        return [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []

    def check_live_journal(identifier, log):
        # While the session awaits its second turn: the journal is the
        # dispatch's own, private, and the worker's decoys sit beside its seals.
        journal = records / 'dispatches' / identifier / 'turns.jsonl'
        assert log[0]['path'] == str(journal), (log[0], journal)
        assert stat.S_IMODE(journal.stat().st_mode) == 0o600, oct(journal.stat().st_mode)
        token = log[0]['token']
        assert len(token) >= 32, token
        entries = [json.loads(line) for line in journal.read_text().splitlines()]
        assert [(entry['turn'], entry['outcome']) for entry in entries if entry['token'] == token] \
            == [(2, 'failed'), (1, 'succeeded'), (3, 'failed'), (2, 'succeeded')], entries

    def check_journal(identifier, log):
        # Framed unicode turns on held stdin, then EOF once the caller finished.
        frames = [entry['frame'] for entry in log if 'frame' in entry]
        assert [frame['turn'] for frame in frames] == [1, 2], log
        assert frames[0]['message'].endswith(FIRST) and frames[1]['message'] == SECOND, frames
        assert log[-1] == dict(eof=True), log
        token = log[0]['token']
        journal = records / 'dispatches' / identifier / 'turns.jsonl'
        # The token the worker printed is redacted from the transcript, and
        # from everything else cowork kept.
        transcript = output(identifier)
        assert transcript.count(b'[cowork-redacted-credential]') == 2, transcript
        assert SECOND.encode() in transcript, transcript
        kept = [path for path in temp.rglob('*') if path.is_file() and path not in (journal, worker_path, log_path)]
        leaked = [str(path) for path in kept if token.encode() in path.read_bytes()]
        assert not leaked, leaked

    def check_acp(identifier, log):
        received = [entry['received'] for entry in log if 'received' in entry]
        methods = [message.get('method') for message in received]
        assert methods == ['initialize', 'session/new', 'session/prompt', None, 'session/prompt', None], methods
        assert received[0]['params']['protocolVersion'] == 1, received[0]
        assert received[1]['params']['cwd'] == str(temp), received[1]
        # session/new hands the agent the talk-back server alone, in ACP's
        # stdio shape: this cowork in worker mode, naming this dispatch.
        servers = received[1]['params']['mcpServers']
        assert [(server['name'], server['command'], server['args']) for server in servers] == [
            ('worker', str(binary), ['worker'])], servers
        variables = {pair['name']: pair['value'] for pair in servers[0]['env']}
        assert variables['COWORK_DISPATCH_ID'] == identifier, variables
        assert variables['COWORK_CONFIG'] == str(config) and variables['COWORK_RECORDS'] == str(records), variables
        prompts = [message for message in received if message.get('method') == 'session/prompt']
        # Each prompt is the next request id, in the session the worker named.
        assert [prompt['id'] for prompt in prompts] == [2, 3], prompts
        assert {prompt['params']['sessionId'] for prompt in prompts} == {'journey-session'}, prompts
        texts = [prompt['params']['prompt'][0]['text'] for prompt in prompts]
        # The first prompt is the rule, a blank line, then the brief; the reply
        # after it is the reply alone.
        assert texts == [RULE + '\n\n' + FIRST, SECOND], texts
        # Each permission request was answered cancelled, by its own id.
        answers = [message for message in received if message.get('method') is None]
        assert [(answer['id'], answer['result']) for answer in answers] == [
            ('permission-2', dict(outcome=dict(outcome='cancelled'))),
            ('permission-3', dict(outcome=dict(outcome='cancelled')))], answers
        assert log[-1] == dict(eof=True), log
        transcript = output(identifier)
        assert transcript.count(b'"stopReason": "end_turn"') == 2, transcript

    def check_resume(identifier, log):
        spawns = [entry['argv'] for entry in log]
        assert len(spawns) == 3, spawns
        assert spawns[0][0].endswith(FIRST) and '--resume' not in spawns[0], spawns
        # Each reply is a fresh process: its own task, then the handle the
        # process before it reported, never an older one.
        assert spawns[1:] == [[SECOND, '--resume', 'handle-1'], [THIRD, '--resume', 'handle-2']], spawns
        transcript = output(identifier)
        assert all(b'handle-%d' % n in transcript for n in (1, 2, 3)), transcript

    def closed_reply(identifier):
        # The worker read its task, answered, and closed its stdin: the reply
        # finds no reader and the dispatch ends on the failed input, not at the
        # turn's deadline. A reply the deadline settles takes the turn's ten
        # seconds at least, so anything sooner was the failed input, however
        # slow the machine.
        status_until(identifier, lambda status: any(entry.get('closed') for entry in worker_log()),
                     'the worker closed its stdin')
        step('worker closed its stdin')
        sent = time.monotonic()
        answer = request('tools/call', dict(name='dispatch_reply', arguments=dict(
            id=identifier, message=SECOND, expected_turn_id=1)), tolerate=True)
        assert answer.get('resultType') == 'task', answer
        while True:
            read = request('tasks/get', dict(taskId=answer['taskId']))
            if read['status'] != 'working':
                break
            assert time.monotonic() - sent < TURN_SECONDS, 'the reply waited: ' + json.dumps(read)
            time.sleep(.02)
        took = time.monotonic() - sent
        step('reply settled in %.2fs' % took)
        final = status_until(identifier, lambda status: status['completed'], 'completed', ending=True)
        assert took < TURN_SECONDS, took
        assert final['state'] == 'cancelled' and final.get('reason') == 'session.input_failed', final
        assert final['conversation']['transfer-failed'], final

    def output(identifier):
        return base64.b64decode(call('dispatch_output', dict(id=identifier, source='stdout'))['content'])

    worker_path, log_path = worker, log
    started = time.monotonic()
    try:
        answer = request('tools/call', dict(name='dispatch_start', arguments=dict(
            task=FIRST, backend='worker', workspace=str(temp), intent='drivers journey ' + mode, interactive=True)))
        assert answer.get('resultType') == 'task', answer
        identifier = call('dispatch_status', dict(id=answer['taskId']))['id']
        step('started ' + identifier)
        status_until(identifier, awaiting(1), 'awaited turn 1')
        step('turn 1 awaiting')
        if mode == 'closed':
            closed_reply(identifier)
            print('drivers closed: green', flush=True)
            raise SystemExit(0)
        replies = [SECOND, THIRD] if mode == 'resume' else [SECOND]
        for turn, message in enumerate(replies, start=2):
            replied = call('dispatch_reply', dict(id=identifier, message=message, expected_turn_id=turn - 1))
            assert replied['wait']['reason'] == 'turn_ended', replied
            step('reply %d answered' % turn)
            status_until(identifier, awaiting(turn), 'awaited turn %d' % turn)
            step('turn %d awaiting' % turn)
        if mode == 'journal':
            check_live_journal(identifier, worker_log())
        finished = call('dispatch_finish', dict(id=identifier, expected_turn_id=len(replies) + 1))
        assert finished['phase'] == 'closing', finished
        step('finish answered')
        final = status_until(identifier, lambda status: status['completed'], 'completed', ending=True)
        step('completed')
        assert final['state'] == 'succeeded', final
        dict(journal=check_journal, acp=check_acp, resume=check_resume)[mode](identifier, worker_log())
        step('checked')
        print('drivers ' + mode + ': green', flush=True)
    finally:
        if client.poll() is None:
            client.stdin.close()
            try:
                client.wait(timeout=5)
            except subprocess.TimeoutExpired:
                client.kill()
                client.wait(timeout=5)
        daemon_pid = temp / 'run/config.toml.pid'

        def serving():
            try:
                return int(daemon_pid.read_text())
            except (OSError, ValueError):
                return None
        daemon = serving()
        try:
            stopped = subprocess.run([str(binary), 'stop'], env=env, capture_output=True, timeout=30)
        except subprocess.TimeoutExpired as timeout:
            # A stop that never answers is a red too, and must not skip the
            # kills below: that left a loaded runner's daemon running.
            stopped = timeout
        answered = isinstance(stopped, subprocess.CompletedProcess) and stopped.returncode == 0
        # A red leaves what it started behind: end the daemon and any worker
        # this journey saw, by pid, before the temporary folder goes. The pid
        # is read again in case the daemon wrote it after the first look.
        daemon = daemon or serving()
        for pid in ([daemon] if not answered and daemon else []) + sorted(workers):
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        stderr.seek(0)
        print('client stderr:', stderr.read(), flush=True)
        stderr.close()
        daemon_log = temp / 'run/cowork.log'
        if daemon_log.exists() and daemon_log.stat().st_size:
            print('daemon:', daemon_log.read_text()[-4000:], flush=True)
        assert answered, stopped

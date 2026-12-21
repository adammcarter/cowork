"""Read-only legacy fixtures and public tools; never uses the developer's installation."""
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

root = Path(__file__).resolve().parents[2]
binary = next(p.resolve() for p in [root / '.build/debug/cowork', root / '.build/out/Products/Debug/cowork'] if p.exists())
mode = sys.argv[1]
with tempfile.TemporaryDirectory(prefix='cs2-', dir='/tmp') as temporary:
    temp = Path(temporary)
    # Two distinct binaries on PATH, with shell-hostile spelling on the serving one.
    serving = temp / "next bin's" / 'cowork-test'
    serving.parent.mkdir()
    shutil.copy2(binary, serving)
    legacy = temp / 'cowork'
    legacy.write_text('#!/bin/sh\necho WRONG-LEGACY >&2\nexit 99\n')
    legacy.chmod(0o755)
    env = dict(os.environ, PATH=str(temp)+':'+str(serving.parent)+':/usr/bin:/bin',
               COWORK_SESSION='binary-identity', SURFACE2_TOKEN='synthetic-secret-long-enough')
    config = temp / 'config.toml'
    records = temp / 'records'
    env.update(COWORK_CONFIG=str(config), COWORK_RECORDS=str(records))
    config.write_text('''schema = 1
[cli.c]
approval = "auto"
executable = "/bin/sh"
args = ["-c", "sleep 1; printf '%s\\n' '{\\\"type\\\":\\\"result\\\",\\\"result\\\":\\\"ok\\\",\\\"session_id\\\":\\\"handle\\\"}'", "{task}"]
resume_args = ["-c", "sleep 1; printf '%s\\n' '{\\\"type\\\":\\\"result\\\",\\\"result\\\":\\\"ok\\\",\\\"session_id\\\":\\\"handle\\\"}'", "{resume}", "{task}"]
task_delivery = "argv"
output = "stream_json_result"
verdict = "exit_code"
continuation_field = "session_id"
credential = "env:SURFACE2_TOKEN"
''')
    config.chmod(0o600)
    processes = []
    index = 0
    def run(args, **kw):
        return subprocess.run([str(serving)]+args, env=env, capture_output=True, timeout=15, **kw)
    # MCP 2026-07-28 from a client that runs tasks: no initialize, and a launch
    # answers with a task the client polls.
    meta={'io.modelcontextprotocol/protocolVersion':'2026-07-28',
          'io.modelcontextprotocol/clientInfo':dict(name='binary-identity',version='1'),
          'io.modelcontextprotocol/clientCapabilities':{'extensions':{'io.modelcontextprotocol/tasks':{}}}}
    def request(p, method, params):
        global index
        index += 1
        params=dict(params,_meta=meta)
        p.stdin.write((json.dumps(dict(jsonrpc='2.0', id=index, method=method, params=params))+'\n').encode())
        pending=b''
        deadline=time.monotonic()+15
        while time.monotonic()<deadline:
            if not select.select([p.stdout], [], [], .1)[0]: continue
            chunk=os.read(p.stdout.fileno(),65536)
            assert chunk, ('server exited', p.poll(), (temp/'server.log').read_text(), run(['serve']).stderr)
            pending+=chunk
            while b'\n' in pending:
                line,pending=pending.split(b'\n',1)
                answer=json.loads(line)
                if answer.get('id')==index:
                    assert 'error' not in answer,answer
                    return answer['result']
        raise AssertionError('timeout '+method)
    def call(p, name, args, success=True):
        answer=request(p,'tools/call',dict(name=name,arguments=args))
        assert bool(answer.get('isError')) != success, answer
        return answer.get('structuredContent', answer)
    early={}
    def launched(p, name, args):
        # A launch is a task: poll it until the dispatch comes to something.
        answer=request(p,'tools/call',dict(name=name,arguments=args))
        assert answer.get('resultType')=='task' and answer.get('status')=='working', answer
        # While the task works, the dispatch's status reads by the task's id.
        early.clear()
        early.update(call(p,'dispatch_status',dict(id=answer['taskId'])))
        deadline=time.monotonic()+15
        while time.monotonic()<deadline:
            read=request(p,'tasks/get',dict(taskId=answer['taskId']))
            if read['status']!='working':
                assert read['status']=='completed' and not read['result'].get('isError'), read
                return read['result']['structuredContent']
            time.sleep(.1)
        raise AssertionError('task never settled '+name)
    def start_client():
        log=(temp/'server.log').open('ab')
        p=subprocess.Popen([str(serving),'stdio'],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log,bufsize=0)
        processes.append((p,log))
        return p
    def start(p, **extra):
        return launched(p,'dispatch_start',dict(task='work',backend='c',workspace=None,intent='binary-identity',**extra))
    def wait(p, value):
        # No wait tool: the dispatch's status is read until it says completed.
        deadline=time.monotonic()+15
        while time.monotonic()<deadline:
            status=call(p,'dispatch_status',dict(id=value['id']))
            if status['completed']: return
            time.sleep(.1)
        raise AssertionError('never completed '+value['id'])
    try:
        if mode=='attachment':
            p=start_client()
            first=start(p)
            wait(p, first)
            current=first
            for _ in range(2):
                current=launched(p,'dispatch_resume',dict(id=current['id'],task='follow up',intent='binary-identity resume'))
                wait(p,current)
            facts=json.loads((records/'dispatches'/current['id']/'record.json').read_text())['launchFacts']
            assert facts['attachmentProvenance']=='resolvedDefault',facts
            # A credentialed row detaches like any other (decision 10, amended): it launches and settles.
            detached=launched(p,'dispatch_start',dict(task='work',backend='c',workspace=None,intent='detached',workers='detached'))
            wait(p,detached)
            attached=launched(p,'dispatch_resume',dict(id=current['id'],task='override',intent='attached',workers='attached'))
            wait(p,attached)
        elif mode=='warnings':
            config.write_text('''schema = 1
[cli.valid]
approval = "auto"
executable = "/bin/sh"
args = ["{task}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"
[cli.valid.isolate]
var = "SURFACE2_HOME"
seed = "/unused-seed"
[cli.valid.session]
protocol = "stream_json"
driver = "retained-stdin"
args = []
[cli.unknown]
approval = "auto"
executable = "/bin/sh"
args = ["{task}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"
[cli.unknown.session]
protocol = "stream_json"
driver = "unknown-format"
args = []
''')
            with config.open('a') as stream:
                # MCP is a driver cowork no longer has: it reads as unknown, by name.
                stream.write('''
[cli.legacy-mcp]
approval = "auto"
executable = "/bin/sh"
args = ["{task}"]
task_delivery = "argv"
output = "raw"
verdict = "exit_code"
[cli.legacy-mcp.session]
protocol = "stream_json"
driver = "mcp"
args = []
''')
            for driver in ['cowork-session-v1', 'acp']:
                with config.open('a') as stream:
                    stream.write(f"""
[cli.{driver}]
approval = "auto"
executable = "/bin/sh"
args = []
task_delivery = "stdin_raw"
output = "raw"
verdict = "exit_code"
[cli.{driver}.session]
driver = "{driver}"
""")
            p=start_client()
            discovered=call(p,'backend_list',{})
            assert 'unsupported_driver' not in json.dumps(discovered),discovered
            assert 'session.runtime_not_implemented' not in json.dumps(discovered),discovered
            assert 'isolate.unsupported' not in json.dumps(discovered),discovered
            rows={row['id']:row for row in discovered['backends']}
            # The driver rides beside the word as its own field, never joined into it.
            assert rows['unknown']['warnings']==[{'word':'interactive.unknown_driver','driver':'unknown-format'}],rows['unknown']
            assert 'interactive.unknown_driver: unknown-format' not in json.dumps(discovered),discovered
            assert rows['legacy-mcp']['warnings']==[{'word':'interactive.unknown_driver','driver':'mcp'}],rows['legacy-mcp']
        print('binary-identity '+mode+': green')
    finally:
        for p,log in processes:
            if p.poll() is None:
                p.stdin.close()
                try: p.wait(timeout=3)
                except subprocess.TimeoutExpired: p.terminate();p.wait(timeout=3)
            log.close()
        if (temp/'run/config.toml.sock').exists():
            try: daemon=int((temp/'run/config.toml.pid').read_text())
            except (OSError,ValueError): daemon=None
            try: stopped=run(['stop'])
            except subprocess.TimeoutExpired as timeout: stopped=timeout
            answered=isinstance(stopped,subprocess.CompletedProcess) and stopped.returncode==0
            # A daemon that would not stop is ended by pid before the red is
            # reported, so it does not outlive the run.
            if not answered and daemon:
                try: os.kill(daemon,signal.SIGKILL)
                except ProcessLookupError: pass
            assert answered,stopped

"""The pieces every end-to-end journey uses.

An isolated cowork installation, a real interactive Claude Code session driven
through tmux on a private socket, the wire between them, and the verdict that a
journey's checks add up to. Nothing here touches the person's own cowork, their
Claude Code configuration beyond the folder trust Claude Code asks for, or any
tmux session but its own.
"""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[3]
HOME = Path.home()
SERVER_NAME = 'cowork-e2e'


class HarnessError(Exception):
    """The run could not be set up or driven: an error verdict, never a failed one."""


class Installation:
    """A cowork binary, configuration and records root apart from the person's own."""

    def __init__(self, prefix, config_from=None, install=False):
        self.prefix = Path(prefix).resolve()
        for own in (HOME / '.cowork', HOME / '.cowork-next'):
            if self.prefix == own or own in self.prefix.parents:
                raise HarnessError(f'refusing {self.prefix}: it is inside {own}')
        self.binary = self.prefix / 'bin' / 'cowork'
        self.config = self.prefix / 'config.toml'
        self.records = self.prefix / 'records'
        socket = self.prefix / 'run' / (self.config.name + '.sock')
        if len(str(socket)) > 100:
            raise HarnessError(f'socket path {socket} is too long for a Unix socket; use a shorter --prefix')
        if install:
            subprocess.run([str(ROOT / 'scripts' / 'install.sh'), '--source'], check=True,
                           env=dict(os.environ, COWORK_PREFIX=str(self.prefix)))
        if not self.binary.exists():
            raise HarnessError(f'no cowork at {self.binary}; pass --install')
        if not self.config.exists():
            if not config_from:
                raise HarnessError(f'no configuration at {self.config}; pass --config-from')
            shutil.copyfile(config_from, self.config)
        self.config.chmod(0o600)

    def stdio_command(self):
        return [str(self.binary), 'stdio', '--config', str(self.config), '--records', str(self.records)]

    def daemon_pid(self):
        pid_file = self.prefix / 'run' / (self.config.name + '.pid')
        try:
            return int(pid_file.read_text().strip())
        except (OSError, ValueError):
            return None

    def stop_daemon(self):
        return subprocess.run([str(self.binary), 'stop', '--config', str(self.config), '--records', str(self.records)],
                              capture_output=True, text=True, timeout=60)

    def record(self, dispatch):
        path = self.records / 'dispatches' / dispatch / 'record.json'
        return json.loads(path.read_text()) if path.exists() else None


class Wire:
    """The proxy's log: every JSON-RPC line between Claude Code and cowork, timed."""

    def __init__(self, path):
        self.path = Path(path)

    def lines(self):
        if not self.path.exists():
            return []
        out = []
        for raw in self.path.read_text().splitlines():
            stamp, direction, text = raw.split(' ', 2)
            try:
                message = json.loads(text)
            except ValueError:
                message = None
            out.append(dict(at=float(stamp), direction=direction, message=message, text=text))
        return out

    def requests(self, method, name=None):
        return [line for line in self.lines() if line['direction'] == 'C->S' and line['message']
                and line['message'].get('method') == method
                and (name is None or line['message'].get('params', {}).get('name') == name)]

    def answer_to(self, request):
        identifier = request['message'].get('id')
        for line in self.lines():
            if line['direction'] == 'S->C' and line['message'] and line['message'].get('id') == identifier \
                    and ('result' in line['message'] or 'error' in line['message']):
                return line
        return None

    def task_answers(self, task):
        """Every server answer that reports on one task, oldest first."""
        asked = {line['message'].get('id') for line in self.lines() if line['direction'] == 'C->S' and line['message']
                 and line['message'].get('method') in ('tasks/get', 'tasks/result')
                 and line['message'].get('params', {}).get('taskId') == task}
        return [line for line in self.lines() if line['direction'] == 'S->C' and line['message']
                and line['message'].get('id') in asked and 'result' in line['message']]

    def notifications(self, method):
        return [line for line in self.lines() if line['direction'] == 'S->C' and line['message']
                and line['message'].get('method') == method]


class Session:
    """One interactive Claude Code, its only MCP server the installation under test.

    Driven through tmux on a private socket, so ending it can reach nothing else.
    Every key sent is counted: a check that says Claude woke on its own reads the
    count.
    """

    def __init__(self, installation, folder, claude, model):
        self.folder = Path(folder)
        self.work = self.folder / 'work'
        self.work.mkdir(parents=True, exist_ok=True)
        self.wire = Wire(self.folder / 'wire.log')
        self.socket = f'cowork-e2e-{os.getpid()}'
        self.keys_sent = []
        mcp = {'mcpServers': {SERVER_NAME: {
            'type': 'stdio', 'command': '/usr/bin/python3',
            'args': ['-I', str(Path(__file__).with_name('proxy.py'))],
            'env': {'E2E_SERVER': json.dumps(installation.stdio_command()), 'E2E_WIRE_LOG': str(self.wire.path)}}}}
        (self.folder / 'mcp.json').write_text(json.dumps(mcp, indent=1))
        settings = {'env': {'CLAUDE_CODE_EXPERIMENTAL_CODE_MODE': '0', 'MCP_PROTOCOL_NEGOTIATION': 'auto'},
                    'permissions': {'allow': [f'mcp__{SERVER_NAME}', 'ListMcpResourcesTool', 'ReadMcpResourceTool']}}
        (self.folder / 'settings.json').write_text(json.dumps(settings))
        self.command = [claude, '--model', model, '--strict-mcp-config', '--mcp-config', str(self.folder / 'mcp.json'),
                        '--settings', str(self.folder / 'settings.json')]

    def tmux(self, *args, check=True):
        return subprocess.run(['tmux', '-L', self.socket, *args], capture_output=True, text=True, check=check)

    def start(self, ready_timeout=90):
        self.tmux('new-session', '-d', '-s', 'e2e', '-x', '200', '-y', '50', '-c', str(self.work),
                  shlex.join(self.command))
        deadline = time.monotonic() + ready_timeout
        trusted = False
        while time.monotonic() < deadline:
            pane = self.pane()
            if not trusted and 'trust' in pane.lower() and 'folder' in pane.lower():
                # The one ~/.claude.json change: trusting the run's own folder. The
                # prompt starts on "No, exit", so move to "Yes" first.
                self._keys('Down')
                time.sleep(0.5)
                self._keys('Enter')
                trusted = True
            elif self.wire.requests('tools/list') and ('? for shortcuts' in pane or '❯' in pane):
                self.keys_sent.clear()
                return
            time.sleep(1)
        raise HarnessError('Claude Code did not come up with cowork connected:\n' + self.pane())

    def prompt(self, text):
        self._keys('-l', text)
        time.sleep(0.5)
        self._keys('Enter')

    def wait_for(self, condition, timeout, every=2):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if condition():
                return True
            time.sleep(every)
        return False

    def pane(self):
        result = self.tmux('capture-pane', '-p', '-J', '-S', '-', '-t', 'e2e', check=False)
        return result.stdout

    def transcript(self):
        """Claude Code's own record of this conversation, found by its working folder."""
        name = ''.join(c if c.isalnum() else '-' for c in str(self.work.resolve()))
        folder = HOME / '.claude' / 'projects' / name
        files = sorted(folder.glob('*.jsonl'), key=lambda p: p.stat().st_mtime) if folder.exists() else []
        if not files:
            return []
        return [json.loads(line) for line in files[-1].read_text().splitlines() if line.strip()]

    def stop(self):
        (self.folder / 'pane.txt').write_text(self.pane())
        entries = self.transcript()
        kept = [e for e in entries if e.get('type') in ('user', 'assistant')]
        (self.folder / 'session.jsonl').write_text(''.join(json.dumps(e) + '\n' for e in kept))
        self.tmux('kill-server', check=False)

    def _keys(self, *keys):
        self.keys_sent.append(keys)
        self.tmux('send-keys', '-t', 'e2e', *keys)


class Check:
    """One thing a journey looked for, and what it saw."""

    def __init__(self, name, passed, saw):
        self.name, self.passed, self.saw = name, bool(passed), saw

    def as_dict(self):
        return dict(name=self.name, passed=self.passed, saw=self.saw)


def verdict(checks, error=None):
    """pass when every check passed, fail when any did not, error when the run broke first."""
    if error:
        return 'error'
    return 'pass' if checks and all(c.passed for c in checks) else 'fail'


def record_verdict(workspace, use_case, route, status, message, attachments):
    command = ['use-cases', 'record', use_case, route, status, message, '--json', '--workspace', str(workspace)]
    for path in attachments:
        if Path(path).exists():
            command += ['--attach', str(path)]
    return subprocess.run(command, capture_output=True, text=True)

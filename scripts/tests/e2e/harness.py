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
import tomllib
import uuid

ROOT = Path(__file__).resolve().parents[3]
HOME = Path.home()
SERVER_NAME = 'cowork-e2e'


class HarnessError(Exception):
    """The run could not be set up or driven: an error verdict, never a failed one."""


class Installation:
    """A cowork binary, configuration and records root apart from the person's own."""

    def __init__(self, prefix, config_from=None, install=False):
        self.prefix = Path(prefix).resolve()
        for own in (HOME / '.cowork',):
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

    def takes_effort(self, backend):
        """Whether the CLI row a backend id runs on names effort_args; a provider backend is left as asked."""
        rows = tomllib.loads(self.config.read_text()).get('cli', {})
        row = rows.get((backend or '').split('/', 1)[0])
        return row is None or 'effort_args' in row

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
        """Every logged line, each with the connection it was on: a reconnect starts ids again."""
        if not self.path.exists():
            return []
        out, connection = [], 0
        for raw in self.path.read_text().splitlines():
            stamp, direction, text = raw.split(' ', 2)
            if direction == '---':
                connection += 1
                continue
            try:
                message = json.loads(text)
            except ValueError:
                message = None
            out.append(dict(at=float(stamp), direction=direction, message=message, text=text, connection=connection))
        return out

    def connections(self):
        """When each connection began, oldest first."""
        if not self.path.exists():
            return []
        return [float(raw.split(' ', 1)[0]) for raw in self.path.read_text().splitlines() if ' --- ' in raw]

    def requests(self, method, name=None):
        return [line for line in self.lines() if line['direction'] == 'C->S' and line['message']
                and line['message'].get('method') == method
                and (name is None or line['message'].get('params', {}).get('name') == name)]

    def answer_to(self, request):
        identifier = request['message'].get('id')
        for line in self.lines():
            if line['direction'] == 'S->C' and line['connection'] == request['connection'] and line['message'] \
                    and line['message'].get('id') == identifier \
                    and ('result' in line['message'] or 'error' in line['message']):
                return line
        return None

    def task_asks(self, task):
        """Every tasks/get or tasks/result Claude Code sent about one task, on any connection."""
        return [line for line in self.lines() if line['direction'] == 'C->S' and line['message']
                and line['message'].get('method') in ('tasks/get', 'tasks/result')
                and line['message'].get('params', {}).get('taskId') == task]

    def task_answers(self, task):
        """Every server answer that reports on one task, oldest first."""
        asked = {(line['connection'], line['message'].get('id')) for line in self.task_asks(task)}
        return [line for line in self.lines() if line['direction'] == 'S->C' and line['message']
                and (line['connection'], line['message'].get('id')) in asked
                and ('result' in line['message'] or 'error' in line['message'])]

    def notifications(self, method):
        return [line for line in self.lines() if line['direction'] == 'S->C' and line['message']
                and line['message'].get('method') == method]


class Session:
    """One interactive Claude Code, its only MCP server the installation under test.

    Driven through tmux on a private socket, so ending it can reach nothing else.
    Every key sent is counted: a check that says Claude woke on its own reads the
    count.
    """

    def __init__(self, installation, folder, claude, model, isolate=True):
        self.folder = Path(folder)
        # One working folder per installation, so Claude Code asks to trust it once
        # and ~/.claude.json gains one entry for every run of this installation.
        self.work = installation.prefix / 'e2e-work'
        self.work.mkdir(parents=True, exist_ok=True)
        self.installation = installation
        self.session_id = str(uuid.uuid4())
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
        self.command = [claude, '--model', model, '--session-id', self.session_id,
                        '--strict-mcp-config', '--mcp-config', str(self.folder / 'mcp.json'),
                        '--settings', str(self.folder / 'settings.json')]
        if isolate:
            # The person's own settings carry their plugins, hooks, permission mode
            # and status line; a run reads none of them. What --setting-sources
            # cannot reach (the user CLAUDE.md, auto-memory, managed settings) is
            # named in the runner's report.
            # dontAsk denies anything not allowed in settings.json rather than
            # waiting on a prompt nobody will answer; --no-chrome drops the
            # browser server the person's install would otherwise add.
            self.command += ['--setting-sources', 'project,local', '--permission-mode', 'dontAsk', '--no-chrome']

    def tmux(self, *args, check=True):
        return subprocess.run(['tmux', '-L', self.socket, *args], capture_output=True, text=True, check=check)

    def start(self, ready_timeout=90):
        self.tmux('new-session', '-d', '-s', 'e2e', '-x', '200', '-y', '50', '-c', str(self.work),
                  shlex.join(self.command))
        self.tmux('set-option', '-t', 'e2e', 'remain-on-exit', 'on', check=False)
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

    def keys(self, *keys):
        """Keys a person presses, counted like a prompt."""
        self._keys(*keys)

    def choose(self, label, tries=12):
        """Move a menu's ❯ onto the line naming label, by pressing Down, then press Enter."""
        for _ in range(tries):
            if any('❯' in line and label in line for line in self.pane().splitlines()[-40:]):
                self._keys('Enter')
                return True
            self._keys('Down')
            time.sleep(0.7)
        return False

    def reconnect(self):
        """/mcp reconnect <this run's server>: what a person types to reconnect it.

        The command names the server outright. A bare /mcp leaves the choice to
        Claude Code's menu and its completions, which on 2.1.353 reconnected
        another server ("Reconnected to easel.") and never this one.
        """
        before = len(self.wire.connections())
        self._keys('-l', f'/mcp reconnect {SERVER_NAME}')
        time.sleep(0.5)
        self._keys('Enter')
        if not self.wait_for(lambda: len(self.wire.connections()) > before and self.wire.requests('tools/list'), 60, 1):
            raise HarnessError('no new connection after /mcp reconnect ' + SERVER_NAME + ':\n' + self.pane()[-3000:])
        # The new connection lists its tools before Claude Code paints its
        # message, so the pane is read until it says so, not at that instant.
        if not self.wait_for(lambda: f'Reconnected to {SERVER_NAME}' in self.pane(), 30, 1):
            raise HarnessError('/mcp reconnect did not say it reconnected ' + SERVER_NAME + ':\n' + self.pane()[-3000:])
        time.sleep(2)

    def stop_task(self):
        """Open the background task view and press x on the task it shows."""
        self._keys('Down')
        time.sleep(1)
        self._keys('Enter')
        time.sleep(1.5)
        view = self.pane()
        if 'x to stop' not in view:
            # several tasks: a list first; the newest is selected
            self._keys('Enter')
            time.sleep(1.5)
            view = self.pane()
        if 'x to stop' not in view:
            raise HarnessError('no background task to stop:\n' + view[-3000:])
        self._keys('x')
        time.sleep(1)
        self._keys('Escape')
        time.sleep(0.5)

    def quit(self):
        """Leave Claude Code the way a person does."""
        self._keys('-l', '/exit')
        time.sleep(0.5)
        self._keys('Enter')
        time.sleep(2)
        asked = 'Background work is running' in self.pane()
        if asked:
            # With background work running Claude Code asks first; Enter takes its first choice, Exit and stop tasks.
            self.choose('Exit and stop tasks')
        if not self.wait_for(lambda: not self.alive(), 30, 1):
            raise HarnessError('Claude Code was still running 30 s after /exit')
        return 'exit and stop tasks' if asked else 'exit'

    def alive(self):
        """Claude Code is still running in its pane."""
        dead = self.tmux('display-message', '-p', '-t', 'e2e', '#{pane_dead}', check=False)
        return dead.returncode == 0 and dead.stdout.strip() == '0'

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
        """Claude Code's own record of this conversation, found by the session id it was started with."""
        name = ''.join(c if c.isalnum() else '-' for c in str(self.work.resolve()))
        path = HOME / '.claude' / 'projects' / name / f'{self.session_id}.jsonl'
        if not path.exists():
            return []
        out = []
        for line in path.read_text().splitlines():
            try:
                out.append(json.loads(line))
            except ValueError:
                pass  # a line Claude Code is still writing
        return out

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

"""End-to-end journeys: a real Claude Code session against a real cowork install.

  python3 scripts/tests/e2e/run.py launch --route real-run-provider --backend <id> \\
      --prefix <dir> [--install] [--config-from <config.toml>] [--effort low] \\
      --workspace <use-cases root> [--claude <Claude Code binary>] [--model haiku] \\
      [--evidence <dir>] [--plant-failure] [--no-record]

Each journey drives one interactive Claude Code through tmux with the prompt a
person would type, sends nothing more, and then reads what happened from the
ground: the JSON-RPC lines on the wire, cowork's dispatch records and Claude
Code's own transcript. The pane is kept as evidence only.

Each check sits inside the validation marker of the route it proves, so a change
to a check makes that route's verdict out of date. A journey's checks become one
verdict for its route through `use-cases record`: pass when every check passed,
fail when any did not, error when the run broke before it could look. checks.json,
the wire log, the pane and the records go with the verdict as evidence.

--plant-failure adds one check that cannot pass (it expects a wrong answer), to
prove a failing check reaches the verdict as failed.

Never pass a prefix inside the person's own cowork folders; the installation
refuses one. Ending a run stops only the tmux server and daemon this run started.
"""
import argparse
import json
from pathlib import Path
import shutil
import sys
import time

from harness import Check, HarnessError, Installation, Session, record_verdict, verdict

LAUNCH = 'e2e.launch.a-task-wakes-the-session-with-its-answer'
LAUNCH_JSON_STREAM = 'e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer'
LAUNCH_ROUTES = {'real-run-provider': LAUNCH, 'real-run-cli-raw': LAUNCH, 'real-run-cli-json-stream': LAUNCH_JSON_STREAM}


def launch(session, installation, options):
    """Row 5.c: a task on one backend wakes Claude when it ends, with the worker's answer."""
    left, right, answer = 17, 23, '391'
    task = f'What is {left} multiplied by {right}? Reply with just the number.'
    assert answer not in task, 'the answer must have to be worked out, not copied from the task'
    effort = f', effort "{options.effort}"' if options.effort else ''
    grant = 'null' if options.grant == 'null' else f'"{options.grant}"'
    session.prompt(
        f'Use only the {SERVER} MCP tools. Call dispatch_start with backend "{options.backend}"{effort}, '
        f'workspace {grant}, intent "e2e launch", and task: "{task}" '
        'Then end your turn at once without calling any other tool. '
        'When you are later told the task finished, reply with one line: DONE <what the worker answered>.')

    def started():
        return session.wire.requests('tools/call', 'dispatch_start')

    def completed():
        task_id = _task_id(session)
        return task_id and any(_status(a) == 'completed' for a in session.wire.task_answers(task_id))

    def replied():
        return completed() and _assistant_text_after(session, _completion_time(session))

    def refused():
        answer = session.wire.answer_to(started()[0]) if started() else None
        return answer is not None and answer['message'].get('result', {}).get('resultType') != 'task'

    session.wait_for(lambda: replied() or refused(), timeout=options.timeout)

    checks = []
    start_answer = session.wire.answer_to(started()[0]) if started() else None
    task_id = _task_id(session)
    final = next((a for a in session.wire.task_answers(task_id) if _status(a) == 'completed'), None) if task_id else None
    dispatch = _dispatch_id(final)
    record = installation.record(dispatch) if dispatch else None
    if record:
        shutil.copyfile(installation.records / 'dispatches' / dispatch / 'record.json', session.folder / 'record.json')

    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.task-started
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.task-started
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.task-started
    result = (start_answer or {}).get('message', {}).get('result', {})
    checks.append(Check('the start answers with a background task at once',
                        result.get('resultType') == 'task' and result.get('status') == 'working',
                        dict(resultType=result.get('resultType'), status=result.get('status'), taskId=task_id)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.task-started
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.task-started
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.task-started

    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.woken-without-input
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.woken-without-input
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.woken-without-input
    woke_with = _assistant_text_after(session, _completion_time(session)) if final else None
    notified = _task_notifications(session)
    checks.append(Check('when the worker ends Claude is woken by a task notification, with no more keys sent, and takes a turn',
                        final is not None and notified and woke_with is not None and len(session.keys_sent) == 2,
                        dict(task_completed=final is not None, task_notifications=notified,
                             keys_sent_after_ready=len(session.keys_sent), claude_said_after=woke_with)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.woken-without-input
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.woken-without-input
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.woken-without-input

    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.answer-in-result
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.answer-in-result
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.answer-in-result
    shown = _answer_display(final)
    checks.append(Check(f"the task's result, as the server sent it, gives the worker's answer as {answer}",
                        shown == answer, dict(answer_display=shown)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.answer-in-result
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.answer-in-result
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.answer-in-result

    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.record-succeeded
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.record-succeeded
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.record-succeeded
    ending = (record or {}).get('ending', {})
    checks.append(Check('the dispatch record reads succeeded', ending.get('state') == 'succeeded',
                        dict(dispatch=dispatch, ending=ending)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.record-succeeded
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.record-succeeded
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.record-succeeded

    if options.plant_failure:
        # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.planted-failure
        # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.planted-failure
        # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.planted-failure
        wrong = str(int(answer) + 1)
        checks.append(Check(f'PLANTED: the result gives the answer as {wrong}, which it is not',
                            _answer_display(final) == wrong, dict(planted=True, looked_for=wrong)))
        # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.planted-failure
        # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.planted-failure
        # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.planted-failure
    return checks


JOURNEYS = {'launch': (LAUNCH_ROUTES, launch)}
SERVER = 'cowork-e2e'


def main():
    options = _arguments()
    routes, journey = JOURNEYS[options.journey]
    if options.route not in routes:
        sys.exit(f'{options.journey} proves {", ".join(routes)}; --route {options.route} is not one of them')
    use_case = routes[options.route]
    folder = Path(options.evidence) / f'{options.journey}-{options.route}-{time.strftime("%Y%m%d-%H%M%S")}'
    folder.mkdir(parents=True)
    checks, error, session, installation = [], None, None, None
    try:
        installation = Installation(options.prefix, options.config_from, options.install)
        session = Session(installation, folder, options.claude, options.model)
        session.start()
        checks = journey(session, installation, options)
    except HarnessError as failure:
        error = str(failure)
    finally:
        if session:
            session.stop()
        if installation:
            stopped = installation.stop_daemon()
            (folder / 'daemon-stop.txt').write_text(stopped.stdout + stopped.stderr)
    status = verdict(checks, error)
    report = dict(use_case=use_case, route=options.route, status=status, error=error,
                  backend=options.backend, checks=[c.as_dict() for c in checks])
    (folder / 'checks.json').write_text(json.dumps(report, indent=1))
    failed = [c.name for c in checks if not c.passed]
    message = error or (f'{len(checks)} checks passed' if status == 'pass'
                        else f'{len(failed)} of {len(checks)} checks failed: ' + '; '.join(failed))
    print(json.dumps(report, indent=1))
    if not options.no_record:
        recorded = record_verdict(options.workspace, use_case, options.route, status, f'{options.backend}: {message}',
                                  [folder / n for n in ('checks.json', 'wire.log', 'pane.txt', 'record.json', 'session.jsonl')])
        (folder / 'recorded.txt').write_text(recorded.stdout + recorded.stderr)
        print(recorded.stdout + recorded.stderr)
        if recorded.returncode:
            sys.exit(2)
    sys.exit(0 if status == 'pass' else 1)


def _arguments():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('journey', choices=sorted(JOURNEYS))
    parser.add_argument('--route', required=True)
    parser.add_argument('--backend', required=True)
    parser.add_argument('--effort')
    parser.add_argument('--grant', default='null',
                        help='the workspace dispatch_start is given: null (a provider backend takes no other), provisioned, or a path')
    parser.add_argument('--prefix', required=True, help='the isolated installation: bin/cowork, config.toml, records')
    parser.add_argument('--install', action='store_true', help='build this checkout into --prefix first')
    parser.add_argument('--config-from', help='copied to <prefix>/config.toml when none is there')
    parser.add_argument('--claude', default='claude', help='the Claude Code binary itself, not a launcher')
    parser.add_argument('--model', default='haiku')
    parser.add_argument('--workspace', required=True,
                        help='the use-cases workspace the verdict is recorded in; never defaults to this checkout, '
                             'so a real run cannot block its pre-push gate by accident')
    parser.add_argument('--evidence', default='.e2e-evidence')
    parser.add_argument('--timeout', type=int, default=600)
    parser.add_argument('--plant-failure', action='store_true')
    parser.add_argument('--no-record', action='store_true')
    return parser.parse_args()


def _status(answer):
    return answer['message']['result'].get('status')


def _task_id(session):
    starts = session.wire.requests('tools/call', 'dispatch_start')
    answer = session.wire.answer_to(starts[0]) if starts else None
    return answer and answer['message'].get('result', {}).get('taskId')


def _completion_time(session):
    task_id = _task_id(session)
    done = [a for a in session.wire.task_answers(task_id) if _status(a) == 'completed'] if task_id else []
    return done[0]['at'] if done else None


def _assistant_text_after(session, moment):
    """Claude's first words written after a moment, from its own transcript."""
    if moment is None:
        return None
    for entry in session.transcript():
        if entry.get('type') != 'assistant':
            continue
        stamp = entry.get('timestamp')
        if not stamp or _epoch(stamp) < moment:
            continue
        for part in entry.get('message', {}).get('content', []):
            if isinstance(part, dict) and part.get('type') == 'text' and part.get('text', '').strip():
                return part['text'].strip()
    return None


def _answer_display(answer):
    """The answer-display field of a completed task's result, and nothing else in it.

    Searching the whole result for the answer's digits is not enough: a path or a
    fingerprint in it can hold them too.
    """
    if not answer:
        return None
    result = answer['message']['result'].get('result', {})
    structured = result.get('structuredContent') or {}
    if 'answer-display' in structured:
        value = structured['answer-display']
    else:
        lines = [line for part in result.get('content', []) if part.get('type') == 'text'
                 for line in part.get('text', '').splitlines() if line.startswith('answer-display:')]
        value = lines[0].split(':', 1)[1] if lines else None
    if value is None or value == 'null':
        return None
    return str(value).strip().strip('\u2068\u2069').strip() or None


def _task_notifications(session):
    """The wakes Claude Code gave itself: user turns it wrote, never keys the runner sent."""
    found = []
    for entry in session.transcript():
        content = entry.get('message', {}).get('content') if entry.get('type') == 'user' else None
        if isinstance(content, str) and content.startswith('<task-notification>'):
            found.append(content.split('</status>')[0].split('<status>')[-1])
    return found


def _epoch(stamp):
    from datetime import datetime
    return datetime.fromisoformat(stamp.replace('Z', '+00:00')).timestamp()


def _dispatch_id(answer):
    if not answer:
        return None
    text = json.dumps(answer['message']['result'])
    import re
    found = re.search(r'd_[0-9A-Z]{26}', text)
    return found.group(0) if found else None


if __name__ == '__main__':
    main()

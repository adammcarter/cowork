"""The journeys: one function per row of the end-to-end table, each returning its checks.

A journey drives the session the way a person would, then reads what happened
from the ground: the wire between Claude Code and cowork, cowork's dispatch
records, the worker's process, and Claude Code's own transcript. Each check
sits inside the validation marker of the route it proves.
"""
import json
import os
import re
import select
import signal
import subprocess
import time
import urllib.request
from datetime import datetime
from pathlib import Path

from harness import Check, HarnessError, SERVER_NAME

PREAMBLE = f'Use only the {SERVER_NAME} MCP tools. '
SINCE_2001 = 978307200  # cowork's record times count from 2001-01-01
ID = re.compile(r'd_[0-9A-Z]{26}')
ISOLATES = '\u2068\u2069'
PARENT_TOOLS = ('dispatch_start', 'dispatch_status', 'dispatch_list', 'dispatch_reply', 'dispatch_resume',
                'dispatch_cancel', 'dispatch_output', 'dispatch_tags', 'dispatch_finish',
                'backend_list', 'backend_models', 'backend_prove')


# ---- driving


def start_prompt(options, task, intent, workers=None, then='Then end your turn at once without calling any other tool.',
                 backend=None):
    parts = [f'backend "{backend or options.backend}"']
    if options.effort and not backend:
        parts.append(f'effort "{options.effort}"')
    parts.append('workspace null (the bare JSON literal null, unquoted: the quoted string "null" is refused)' if options.grant == 'null'
                 else f'workspace "{options.grant}"')
    parts.append(f'intent "{intent}"')
    if workers:
        parts.append(f'workers "{workers}"')
    return f'Call dispatch_start with {", ".join(parts)}, and task: "{task}" {then}'


def wait_settled(session, options, name, index=0, timeout=None):
    """Wait until the index-th call of a tool was refused, or its task ended and Claude spoke after; its task id."""
    def settled():
        call = nth_call(session, name, index)
        if not call or not call[1]:
            return False
        task_id = task_of(call[1])
        if not task_id:
            return True
        over = ended(session, task_id)
        return over is not None and said_after(session, over['at']) is not None
    session.wait_for(settled, timeout or options.timeout)
    call = nth_call(session, name, index)
    return task_of(call[1]) if call and call[1] else None


def wait_running(session, installation, task, timeout=180):
    """The dispatch whose task text is task, once its worker process is up; its id and pid."""
    found = {}

    def up():
        dispatch = dispatch_for(installation, task)
        record = installation.record(dispatch) if dispatch else None
        if record and record.get('pid') and alive(record['pid']):
            found.update(dispatch=dispatch, pid=record['pid'])
            return True
        return False
    if not session.wait_for(up, timeout):
        raise HarnessError(f'no worker came up for: {task}')
    return found['dispatch'], found['pid']


def wait_ended(installation, dispatch, timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        record = installation.record(dispatch) or {}
        if record.get('ending'):
            return record
        time.sleep(2)
    return installation.record(dispatch) or {}


def wait_gone(pid, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not alive(pid):
            return True
        time.sleep(1)
    return not alive(pid)


# ---- reading the ground


def calls(session, name):
    """(request, answer) for every tools/call of one tool, oldest first."""
    return [(r, session.wire.answer_to(r)) for r in session.wire.requests('tools/call', name)]


def nth_call(session, name, index=0):
    found = calls(session, name)
    return found[index] if len(found) > index else None


def arguments(call):
    return (call or ({},))[0].get('message', {}).get('params', {}).get('arguments', {}) if call else {}


def result(answer):
    return ((answer or {}).get('message') or {}).get('result') or {}


def error(answer):
    return ((answer or {}).get('message') or {}).get('error')


def inner(value):
    """A task's result carries the tool's result inside it; a tool's result is itself."""
    return value['result'] if isinstance(value.get('result'), dict) else value


def text(value):
    """Every text part of a tool result, or of a task's result, joined."""
    if not value:
        return ''
    return '\n'.join(p.get('text', '') for p in inner(value).get('content', []) if isinstance(p, dict))


def refused(answer):
    """A JSON-RPC error, or a result that says isError: either way, what it said."""
    if error(answer):
        return json.dumps(error(answer))
    if inner(result(answer)).get('isError'):
        return text(result(answer)) or json.dumps(result(answer))
    return None


def field(value, name):
    """One field of a cowork answer, from its structured content or its name: value lines."""
    if not value:
        return None
    structured = inner(value).get('structuredContent') or {}
    if name in structured:
        found = structured[name]
    else:
        lines = [line for line in text(value).splitlines() if line.startswith(name + ':')]
        found = lines[0].split(':', 1)[1] if lines else None
    if found is None or found == 'null':
        return None
    return str(found).strip().strip(ISOLATES).strip() or None


def cursor_of(value):
    """The cursor an answer hands on, wherever it carries one; None when it gives none."""
    structured = inner(value).get('structuredContent') or {}
    for key, found in structured.items():
        if 'cursor' in key and isinstance(found, str) and found:
            return found
    for line in text(value).splitlines():
        key, _, found = line.partition(':')
        if 'cursor' in key and found.strip() not in ('', 'null', 'none', 'absent'):
            return found.strip().strip(ISOLATES).strip()
    return None


def task_of(answer):
    begun = result(answer)
    return begun.get('taskId') if begun.get('resultType') == 'task' else None


def statuses(session, task):
    return [result(a).get('status') or ('error' if error(a) else None) for a in session.wire.task_answers(task)]


def ended(session, task):
    """The first answer that reports a task over: completed, failed or cancelled."""
    if not task:
        return None
    for answer in session.wire.task_answers(task):
        if result(answer).get('status') in ('completed', 'failed', 'cancelled') or error(answer):
            return answer
    return None


def server_said(session, words, after=0, before=None):
    """Whether anything cowork sent Claude Code in a window holds these words."""
    return any(line['direction'] == 'S->C' and words in line['text'] and line['at'] >= after
               and (before is None or line['at'] < before) for line in session.wire.lines())


def said_after(session, moment):
    """Claude's first words written after a moment, from its own transcript."""
    if moment is None:
        return None
    for entry in session.transcript():
        if entry.get('type') != 'assistant' or not entry.get('timestamp') or epoch(entry['timestamp']) < moment:
            continue
        for part in entry.get('message', {}).get('content', []):
            if isinstance(part, dict) and part.get('type') == 'text' and part.get('text', '').strip():
                return part['text'].strip()
    return None


def wakes(session, after=0, before=None):
    """The task notifications Claude Code woke itself with: user turns it wrote, never keys sent."""
    found = []
    for entry in session.transcript():
        content = entry.get('message', {}).get('content') if entry.get('type') == 'user' else None
        if isinstance(content, str) and content.startswith('<task-notification>'):
            at = epoch(entry['timestamp']) if entry.get('timestamp') else 0
            if at >= after and (before is None or at < before):
                found.append(content.split('</status>')[0].split('<status>')[-1])
    return found


def epoch(stamp):
    return datetime.fromisoformat(stamp.replace('Z', '+00:00')).timestamp()


RUN_STARTED = time.time()


def dispatch_for(installation, task):
    """The newest dispatch started in this run whose task is exactly this text."""
    folder = installation.records / 'dispatches'
    best = None
    for record_file in folder.glob('d_*/record.json') if folder.exists() else []:
        try:
            record = json.loads(record_file.read_text())
        except ValueError:
            continue
        if record.get('startedAt', 0) + SINCE_2001 < RUN_STARTED - 5:
            continue
        if (record.get('task') or '').strip() == task.strip() and (best is None or record.get('startedAt', 0) > best[0]):
            best = (record.get('startedAt', 0), record['id'])
    return best and best[1]


def dispatch_count(installation):
    folder = installation.records / 'dispatches'
    return len(list(folder.glob('d_*'))) if folder.exists() else 0


def keep_record(session, installation, dispatch, name='record.json'):
    record = installation.record(dispatch) if dispatch else None
    if record:
        (session.folder / name).write_text(json.dumps(record, indent=1))
    return record


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def launch(session, installation, options):
    """Row 5.c: a task on one backend wakes Claude when it ends, with the worker's answer."""
    answer = '391'
    task = 'What is 17 multiplied by 23? Reply with just the number.'
    assert answer not in task, 'the answer must have to be worked out, not copied from the task'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e launch')
                   + ' When you are later told the task finished, reply with one line: DONE <what the worker answered>.')
    task_id = wait_settled(session, options, 'dispatch_start')
    start = nth_call(session, 'dispatch_start')
    final = ended(session, task_id)
    dispatch = dispatch_for(installation, task)
    record = keep_record(session, installation, dispatch)
    checks = []
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.task-started
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.task-started
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.task-started
    begun = result(start and start[1])
    checks.append(Check('the start answers with a background task at once',
                        begun.get('resultType') == 'task' and begun.get('status') == 'working',
                        dict(resultType=begun.get('resultType'), status=begun.get('status'), taskId=task_id)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.task-started
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.task-started
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.task-started
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.woken-without-input
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.woken-without-input
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.woken-without-input
    woke_with = said_after(session, final and final['at'])
    notified = wakes(session)
    checks.append(Check('when the worker ends Claude is woken by a task notification, with no more keys sent, and takes a turn',
                        final is not None and notified and woke_with is not None and len(session.keys_sent) == 2,
                        dict(task_status=final and result(final).get('status'), task_notifications=notified,
                             keys_sent_after_ready=len(session.keys_sent), claude_said_after=woke_with)))
    # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.woken-without-input
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.woken-without-input
    # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.woken-without-input
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.answer-in-result
    # @use-case:e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.answer-in-result
    # @use-case:e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.answer-in-result
    shown = field(result(final), 'answer')
    checks.append(Check(f"the task's result, as the server sent it, gives the worker's answer as {answer}",
                        shown == answer, dict(answer=shown)))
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
                            field(result(final), 'answer') == wrong, dict(planted=True, looked_for=wrong)))
        # @use-case:end e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer#real-run-cli-json-stream.planted-failure
        # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-cli-raw.planted-failure
        # @use-case:end e2e.launch.a-task-wakes-the-session-with-its-answer#real-run-provider.planted-failure
    return checks


def questions(session, installation, options):
    """Row 5.d: a worker's question wakes Claude, the reply reaches the worker, and it finishes with it."""
    task = ('Call the ask_parent tool with the question "' + QUESTION + '". When it answers, call the finish tool '
            'with the summary "colour: " followed by the answer, then stop.')
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e questions')
                   + f' When the worker asks you a question, answer it with dispatch_reply, message "{COLOUR}", naming '
                   'the question it asked, then end your turn. When the work finishes, reply with one line: '
                   'DONE <its summary>.')
    dispatch, _ = wait_running(session, installation, task)
    record = wait_ended(installation, dispatch, options.timeout)
    over_at = record.get('ending', {}).get('at', 0) + SINCE_2001 if record.get('ending') else None
    session.wait_for(lambda: said_after(session, over_at) is not None, 90)
    record = keep_record(session, installation, dispatch) or record
    folder = installation.records / 'dispatches' / dispatch
    (session.folder / 'dispatch-files.txt').write_text('\n'.join(sorted(p.name for p in folder.iterdir())))
    return questions_checks(session, record)


QUESTION, COLOUR = 'Which colour?', 'teal'


def questions_checks(session, record):
    """What the questions journey proves, read from the wire, Claude Code's transcript and the dispatch record."""
    start = nth_call(session, 'dispatch_start')
    start_task = task_of(start[1]) if start and start[1] else None
    reply = nth_call(session, 'dispatch_reply')
    replied_at = reply[0]['at'] if reply else None
    checks = []
    # @use-case:e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.woken-by-the-question
    # cowork answers the launch task with the worker waiting on its caller: the open question is
    # conversation.question, apart from task-display, which every status repeats.
    asked = [a for a in (session.wire.task_answers(start_task) if start_task else [])
             if replied_at is not None and a['at'] < replied_at and open_question(structured(a)) == QUESTION
             and structured(a).get('completed') is False]
    woken = [body for body in wake_bodies(session, before=replied_at) if open_question(notified_result(body)) == QUESTION] \
        if replied_at is not None else []
    checks.append(Check("Claude is woken by the question, and the question's text reaches it",
                        bool(asked) and bool(woken),
                        dict(replied=replied_at is not None, start_task=start_task,
                             task_answers_with_the_open_question=[dict(status=result(a).get('status'),
                                                                       question=structured(a).get('conversation', {}).get('question'))
                                                                  for a in asked],
                             wakes_before_reply=wakes(session, before=replied_at) if replied_at else wakes(session),
                             wakes_carrying_the_open_question=len(woken))))
    # @use-case:end e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.woken-by-the-question
    # @use-case:e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.reply-names-the-question
    asked = arguments(reply)
    checks.append(Check('Claude answers with dispatch_reply, naming the question',
                        reply is not None and COLOUR in str(asked.get('message', '')).lower()
                        and bool(asked.get('answers_question')) and not refused(reply[1]),
                        dict(arguments=asked, refused=reply and refused(reply[1]))))
    # @use-case:end e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.reply-names-the-question
    # @use-case:e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.woken-with-the-summary
    summary = (record.get('ending') or {}).get('answer') or ''
    after_reply = wakes(session, after=replied_at or 0)
    checks.append(Check('Claude is woken again when the worker finishes, and the summary holds the colour Claude gave',
                        bool(after_reply) and COLOUR in summary.lower() and server_said(session, COLOUR, after=replied_at or 0),
                        dict(wakes_after_reply=after_reply, summary=summary[:300], ending=record.get('ending'))))
    # @use-case:end e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.woken-with-the-summary
    # @use-case:e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.one-question-one-answer
    held = (record.get('conversation') or {}).get('questions')
    checks.append(Check('the conversation record holds one question and its one answer',
                        isinstance(held, list) and len(held) == 1 and held[0].get('text') == QUESTION
                        and str(held[0].get('answer') or '').strip().lower() == COLOUR,
                        dict(conversation_questions=held)))
    # @use-case:end e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish#real-run.one-question-one-answer
    return checks


def structured(answer):
    """The structured content of a cowork answer on the wire, or of a task's result: its own, else the JSON its text holds."""
    value = inner(result(answer)) if answer else {}
    found = value.get('structuredContent')
    if isinstance(found, dict):
        return found
    for part in value.get('content', []):
        try:
            parsed = json.loads(part.get('text', '')) if isinstance(part, dict) else None
        except ValueError:
            continue
        if isinstance(parsed, dict):
            return parsed
    return {}


def open_question(answer_fields):
    """The text of the question a worker is waiting on, from cowork's conversation.question."""
    question = ((answer_fields or {}).get('conversation') or {}).get('question') or {}
    return question.get('text') if isinstance(question, dict) else None


def wake_bodies(session, after=0, before=None):
    """The whole text of each task notification Claude Code woke itself with."""
    found = []
    for entry in session.transcript():
        content = entry.get('message', {}).get('content') if entry.get('type') == 'user' else None
        if isinstance(content, str) and content.startswith('<task-notification>'):
            at = epoch(entry['timestamp']) if entry.get('timestamp') else 0
            if at >= after and (before is None or at < before):
                found.append(content)
    return found


def notified_result(body):
    """The cowork answer a task notification carried in its result, parsed; {} when it holds none."""
    inside = body.split('<result>', 1)[-1].split('</result>', 1)[0] if '<result>' in body else ''
    for line in inside.splitlines():
        try:
            parsed = json.loads(line)
        except ValueError:
            continue
        if isinstance(parsed, dict):
            return parsed
    return {}


def resume(session, installation, options):
    """Row 5.e: a finished dispatch is resumed, and the worker still knows what it was told."""
    word = 'falcon'
    task = f'Remember the word "{word}". Reply with just OK.'
    question = 'What word did I ask you to remember? Reply with just the word.'
    assert word not in question
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e resume', then='Then end your turn.')
                   + f' When it finishes, call dispatch_resume with the id of that dispatch, intent "e2e resume", '
                   f'and task "{question}", then end your turn. When that finishes, reply with one line: DONE <its answer>.')
    resumed_task = wait_settled(session, options, 'dispatch_resume')
    final = ended(session, resumed_task)
    first = dispatch_for(installation, task)
    second = dispatch_for(installation, question)
    keep_record(session, installation, first, 'record-first.json')
    record = keep_record(session, installation, second) or {}
    begun = nth_call(session, 'dispatch_resume')
    checks = []
    # @use-case:e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.new-dispatch-as-a-task
    checks.append(Check('a new dispatch starts as a background task, and Claude is woken when it ends',
                        task_of(begun and begun[1]) is not None and final is not None
                        and said_after(session, final['at']) is not None and second not in (None, first),
                        dict(resume_answer=result(begun and begun[1]).get('resultType'), refused=begun and refused(begun[1]),
                             task_status=final and result(final).get('status'), first=first, second=second)))
    # @use-case:end e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.new-dispatch-as-a-task
    # @use-case:e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.remembers-the-word
    shown = field(result(final), 'answer') or ''
    checks.append(Check('its answer holds the word from the first turn', word in shown.lower(),
                        dict(answer=shown, ending=record.get('ending'))))
    # @use-case:end e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.remembers-the-word
    # @use-case:e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.names-what-it-continued
    checks.append(Check('the new dispatch names the one it continued', first is not None and first in json.dumps(record),
                        dict(first=first, record_keys=sorted(record))))
    # @use-case:end e2e.resume.a-finished-dispatch-resumes-with-its-conversation#real-run.names-what-it-continued
    return checks


ROLE = """name = "arith"
description = "Works out the product of two whole numbers"
[[slot]]
name = "left"
description = "The first number"
[[slot]]
name = "right"
description = "The second number"
---
What is {left} multiplied by {right}? Reply with just the number.
"""


def prepare_roles(installation):
    """The role this journey calls, in the installation's own roles folder."""
    folder = installation.prefix / 'roles'
    folder.mkdir(exist_ok=True)
    (folder / 'arith.role').write_text(ROLE)


def roles(session, installation, options):
    """Row 5.e: a role tool starts its role's worker and wakes Claude like any launch; a missing slot is refused."""
    listed = [t for line in session.wire.lines() if line['direction'] == 'S->C' and line['message']
              for t in (result(line).get('tools') or [])]
    tool = next((t for t in listed if t.get('name') == 'role_arith'), None)
    others = {name: value for name, value in (('backend', options.backend), ('workspace', options.grant),
                                               ('intent', 'e2e role'), ('effort', options.effort))
              if tool and name in tool.get('inputSchema', {}).get('properties', {}) and value}
    spelled = ', '.join(f'{k} "{v}"' for k, v in others.items())
    task = 'What is 17 multiplied by 23? Reply with just the number.'
    if tool:
        session.prompt(PREAMBLE + f'Call the role_arith tool with left "17", right "23"'
                       + (f', {spelled}' if spelled else '') + '. Then end your turn at once. '
                       'When you are later told it finished, reply with one line: DONE <what the worker answered>.')
        task_id = wait_settled(session, options, 'role_arith')
    else:
        task_id = None
    final = ended(session, task_id)
    dispatch = dispatch_for(installation, task)
    record = keep_record(session, installation, dispatch) or {}
    before_bad = dispatch_count(installation)
    if tool:
        session.prompt('Now call role_arith again with left "17" only, leaving right out, and the same other arguments. '
                       'Do not retry. Then reply with one line: REFUSED <what it answered>.')
        session.wait_for(lambda: nth_call(session, 'role_arith', 1) and nth_call(session, 'role_arith', 1)[1], 120)
        time.sleep(5)
    bad = nth_call(session, 'role_arith', 1)
    checks = []
    # @use-case:e2e.resume.a-role-tool-launches-its-role#real-run.listed-under-its-name
    checks.append(Check("the tool is listed under the role's name", tool is not None,
                        dict(role_tools=[t.get('name') for t in listed if t.get('name', '').startswith(('role_', 'project_role_'))])))
    # @use-case:end e2e.resume.a-role-tool-launches-its-role#real-run.listed-under-its-name
    # @use-case:e2e.resume.a-role-tool-launches-its-role#real-run.starts-with-the-rendered-task
    begun = nth_call(session, 'role_arith')
    checks.append(Check("the worker starts as a background task with the role's rendered task",
                        task_of(begun and begun[1]) is not None and (record.get('task') or '').strip() == task,
                        dict(resultType=result(begun and begun[1]).get('resultType'),
                             refused=begun and refused(begun[1]), task=record.get('task'))))
    # @use-case:end e2e.resume.a-role-tool-launches-its-role#real-run.starts-with-the-rendered-task
    # @use-case:e2e.resume.a-role-tool-launches-its-role#real-run.woken-with-the-answer
    shown = field(result(final), 'answer')
    checks.append(Check('Claude is woken when it ends, with the answer', shown == '391' and bool(wakes(session)),
                        dict(answer=shown, wakes=wakes(session))))
    # @use-case:end e2e.resume.a-role-tool-launches-its-role#real-run.woken-with-the-answer
    # @use-case:e2e.resume.a-role-tool-launches-its-role#real-run.missing-slot-refused
    checks.append(Check("called without a slot the role needs, it is refused at once with the role's reason, and no worker starts",
                        bad is not None and refused(bad[1]) is not None and task_of(bad[1]) is None
                        and dispatch_count(installation) == before_bad,
                        dict(arguments=arguments(bad), refused=bad and refused(bad[1]),
                             dispatches_before=before_bad, dispatches_after=dispatch_count(installation))))
    # @use-case:end e2e.resume.a-role-tool-launches-its-role#real-run.missing-slot-refused
    return checks


LONG = 'Run the shell command sleep 300, then reply with the word finished. ({})'


def cancel(session, installation, options):
    """Row 5.f: x in the task view, dispatch_cancel, and x after /mcp reconnect each stop the worker."""
    seen = {}
    for way in ('by-x', 'by-dispatch-cancel', 'by-x-after-reconnect'):
        task = LONG.format(way)
        session.prompt(PREAMBLE + start_prompt(options, task, 'e2e cancel ' + way))
        dispatch, pid = wait_running(session, installation, task)
        time.sleep(3)
        asked_at = time.time()
        if way == 'by-dispatch-cancel':
            session.prompt(f'Call dispatch_cancel with id "{dispatch}", then reply with one line: CANCEL <what it answered>.')
            session.wait_for(lambda: said_after(session, asked_at + 1) is not None
                             and nth_call(session, 'dispatch_cancel') is not None, 120)
        else:
            if way == 'by-x-after-reconnect':
                session.reconnect()
            session.stop_task()
        gone = wait_gone(pid, 45)
        record = wait_ended(installation, dispatch, 30)
        keep_record(session, installation, dispatch, f'record-{way}.json')
        seen[way] = dict(dispatch=dispatch, pid=pid, gone=gone, ending=record.get('ending'),
                         told=said_after(session, asked_at + 1) if way == 'by-dispatch-cancel' else None,
                         cancel_call=refused(nth_call(session, 'dispatch_cancel')[1]) if way == 'by-dispatch-cancel'
                         and nth_call(session, 'dispatch_cancel') else None)
    checks = []
    # @use-case:e2e.cancel.a-cancel-stops-the-worker#real-run.by-x
    x = seen['by-x']
    checks.append(Check('x in the task view: the worker process is gone, and its record reads cancelled',
                        x['gone'] and (x['ending'] or {}).get('state') == 'cancelled', x))
    # @use-case:end e2e.cancel.a-cancel-stops-the-worker#real-run.by-x
    # @use-case:e2e.cancel.a-cancel-stops-the-worker#real-run.by-dispatch-cancel
    c = seen['by-dispatch-cancel']
    checks.append(Check('dispatch_cancel: the worker process is gone, its record reads cancelled, and Claude is told so',
                        c['gone'] and (c['ending'] or {}).get('state') == 'cancelled' and c['cancel_call'] is None
                        and 'cancel' in (c['told'] or '').lower(), c))
    # @use-case:end e2e.cancel.a-cancel-stops-the-worker#real-run.by-dispatch-cancel
    # @use-case:e2e.cancel.a-cancel-stops-the-worker#real-run.by-x-after-reconnect
    r = seen['by-x-after-reconnect']
    checks.append(Check('x after /mcp reconnect: the worker process is gone, and its record reads cancelled',
                        r['gone'] and (r['ending'] or {}).get('state') == 'cancelled', r))
    # @use-case:end e2e.cancel.a-cancel-stops-the-worker#real-run.by-x-after-reconnect
    return checks


def reconnect(session, installation, options):
    """Row 5.g: after /mcp reconnect Claude keeps reading the same task and is woken with the answer."""
    task = 'Run the shell command sleep 45, then reply with the product of 17 and 23, just the number.'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e reconnect')
                   + ' When you are later told the task finished, reply with one line: DONE <what the worker answered>.')
    dispatch, pid = wait_running(session, installation, task)
    task_id = task_of(nth_call(session, 'dispatch_start')[1])
    time.sleep(5)
    session.reconnect()
    reconnected_at = session.wire.connections()[-1]
    running_after = alive(pid)
    wait_settled(session, options, 'dispatch_start')
    final = ended(session, task_id)
    keep_record(session, installation, dispatch)
    asks_after = [a for a in session.wire.task_asks(task_id) if a['at'] > reconnected_at]
    checks = []
    # @use-case:e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.worker-keeps-running
    checks.append(Check('the worker keeps running through the reconnect', running_after,
                        dict(pid=pid, alive_after_reconnect=running_after)))
    # @use-case:end e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.worker-keeps-running
    # @use-case:e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.same-task-after-reconnect
    checks.append(Check('Claude carries on reading the same task after the reconnect', bool(asks_after),
                        dict(task=task_id, asks_after_reconnect=len(asks_after), connections=len(session.wire.connections()))))
    # @use-case:end e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.same-task-after-reconnect
    # @use-case:e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.woken-with-the-answer
    shown = field(result(final), 'answer')
    checks.append(Check('Claude is woken when it ends, with the answer',
                        shown == '391' and bool(wakes(session, after=reconnected_at)),
                        dict(task_status=final and result(final).get('status'), answer=shown,
                             wakes_after_reconnect=wakes(session, after=reconnected_at))))
    # @use-case:end e2e.reconnect.a-reconnected-session-still-gets-its-answer#real-run.woken-with-the-answer
    return checks


def daemon_restart(session, installation, options):
    """Row 5.g: the daemon is killed mid-task; the worker goes on, and its answer can be read later."""
    task = 'Run the shell command sleep 40, then reply with the product of 17 and 23, just the number.'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e daemon restart', workers='detached')
                   + ' If you are later told the task ended, reply with one line: TOLD <what you were told>.')
    dispatch, pid = wait_running(session, installation, task)
    task_id = task_of(nth_call(session, 'dispatch_start')[1])
    time.sleep(3)
    daemon = installation.daemon_pid()
    if not daemon:
        raise HarnessError('no daemon pid to kill')
    killed_at = time.time()
    os.kill(daemon, signal.SIGKILL)
    (session.folder / 'killed.txt').write_text(f'daemon pid {daemon} killed at {killed_at:.3f}\n')
    time.sleep(5)
    worker_after = alive(pid)
    session.wait_for(lambda: ended(session, task_id) is not None, 120)
    told = ended(session, task_id)
    session.wait_for(lambda: said_after(session, killed_at) is not None, 60)
    wait_gone(pid, options.timeout)
    asked_at = time.time()
    session.prompt(f'Call dispatch_status with id "{dispatch}", then reply with one line: STATE <its state> ANSWER <its answer>.')
    session.wait_for(lambda: nth_call(session, 'dispatch_status') and nth_call(session, 'dispatch_status')[1]
                     and said_after(session, asked_at + 1) is not None, 120)
    status = nth_call(session, 'dispatch_status')
    if status and refused(status[1]):
        # Not a check: whether the answer is unreadable everywhere, or only on the connection that lost its daemon.
        session.reconnect()
        again_at = time.time()
        session.prompt(f'Call dispatch_status with id "{dispatch}" once more, then reply with one line: STATE <its state>.')
        session.wait_for(lambda: nth_call(session, 'dispatch_status', 1) and nth_call(session, 'dispatch_status', 1)[1]
                         and said_after(session, again_at + 1) is not None, 120)
        again = nth_call(session, 'dispatch_status', 1)
        (session.folder / 'after-reconnect.json').write_text(json.dumps(dict(
            refused=again and refused(again[1]), state=field(result(again and again[1]), 'state'),
            answer=field(result(again and again[1]), 'answer'), daemon=installation.daemon_pid()), indent=1))
    keep_record(session, installation, dispatch)
    # A deliberate stop with the session still open: no daemon comes back until Claude next asks for something.
    stopped = installation.stop_daemon()
    time.sleep(8)
    while_idle = serving_daemons(installation)
    listed_at = time.time()
    session.prompt('Call dispatch_list with scope "session", then reply with one line: LISTED <how many dispatches it showed>.')
    session.wait_for(lambda: any(call[1] and not refused(call[1]) for call in calls(session, 'dispatch_list'))
                     and said_after(session, listed_at + 1) is not None, 120)
    listed = next((call for call in calls(session, 'dispatch_list') if call[1] and not refused(call[1])), None)
    after_call = serving_daemons(installation)
    (session.folder / 'stop.json').write_text(json.dumps(dict(
        stop_exit=stopped.returncode, stop_said=(stopped.stdout + stopped.stderr)[-400:],
        daemons_while_idle=while_idle, daemons_after_call=after_call), indent=1))
    # A deliberate stop under live detached work: the host's poll of the task is the next call, so a
    # daemon comes back while the worker runs, adopts it, and the task ends with its answer.
    live = 'Run the shell command sleep 30, then reply with the product of 19 and 21, just the number.'
    session.prompt(start_prompt(options, live, 'e2e stop live', workers='detached')
                   + ' If you are later told the task ended, reply with one line: TOLD <what you were told>.')
    live_dispatch, live_pid = wait_running(session, installation, live)
    live_task = task_of(calls(session, 'dispatch_start')[-1][1])
    time.sleep(2)
    live_stopped = installation.stop_daemon()
    live_stopped_at = time.time()
    came_back = None
    while alive(live_pid) and time.time() - live_stopped_at < options.timeout:
        if came_back is None and serving_daemons(installation):
            came_back = dict(after_seconds=round(time.time() - live_stopped_at, 1), daemons=serving_daemons(installation),
                             worker_alive=alive(live_pid))
        time.sleep(0.5)
    session.wait_for(lambda: ended(session, live_task) is not None, 120)
    live_told = ended(session, live_task)
    live_record = wait_ended(installation, live_dispatch, 60)
    keep_record(session, installation, live_dispatch, 'record-stop-live.json')
    (session.folder / 'stop-live.json').write_text(json.dumps(dict(
        stop_exit=live_stopped.returncode, came_back=came_back, task_status=live_told and result(live_told).get('status'),
        answer=field(result(live_told), 'answer'), ending=live_record.get('ending')), indent=1))
    checks = []
    # @use-case:e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.told-the-daemon-was-lost
    words = (text(result(told)) + ' ' + json.dumps(result(told))).lower() if told else ''
    checks.append(Check('Claude is woken with the finished answer, not told the work was cancelled',
                        told is not None and result(told).get('status') == 'completed'
                        and field(result(told), 'answer') == '391' and bool(wakes(session, after=killed_at)),
                        dict(task_status=told and result(told).get('status'), answer=field(result(told), 'answer'), said=words[:400],
                             wakes_after_kill=wakes(session, after=killed_at), claude_said=said_after(session, killed_at))))
    # @use-case:end e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.told-the-daemon-was-lost
    # @use-case:e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.worker-keeps-running
    checks.append(Check('the worker keeps running after the daemon is killed', worker_after,
                        dict(pid=pid, alive_five_seconds_after=worker_after)))
    # @use-case:end e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.worker-keeps-running
    # @use-case:e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.status-reads-the-answer
    value = result(status and status[1])
    checks.append(Check('a later dispatch_status, through a new daemon, reads the dispatch ended with its answer',
                        status is not None and not refused(status[1]) and field(value, 'state') == 'succeeded'
                        and field(value, 'answer') == '391',
                        dict(refused=status and refused(status[1]), state=field(value, 'state'),
                             answer=field(value, 'answer'), killed_daemon=daemon,
                             daemon_now=installation.daemon_pid())))
    # @use-case:end e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.status-reads-the-answer
    # @use-case:e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.a-stop-stays-stopped
    checks.append(Check('a deliberate stop with the session open leaves no daemon until Claude next asks for something, '
                        'and that call brings one back',
                        stopped.returncode == 0 and not while_idle and listed is not None and not refused(listed[1])
                        and bool(after_call),
                        dict(stop_exit=stopped.returncode, daemons_while_idle=while_idle, daemons_after_call=after_call,
                             listed_refused=listed and refused(listed[1]), pid_file_after_call=installation.daemon_pid())))
    # @use-case:end e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.a-stop-stays-stopped
    # @use-case:e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.a-poll-brings-back-the-daemon-for-live-work
    live_ending = live_record.get('ending') or {}
    checks.append(Check('a deliberate stop under live detached work: the task poll brings a daemon back while the worker runs, '
                        'and the work ends succeeded with its answer',
                        live_stopped.returncode == 0 and came_back is not None and came_back['worker_alive']
                        and live_ending.get('state') == 'succeeded' and live_ending.get('answer') == '399'
                        and live_told is not None and field(result(live_told), 'answer') == '399',
                        dict(stop_exit=live_stopped.returncode, came_back=came_back, ending_state=live_ending.get('state'),
                             ending_answer=live_ending.get('answer'),
                             task_status=live_told and result(live_told).get('status'),
                             told_answer=field(result(live_told), 'answer'))))
    # @use-case:end e2e.reconnect.a-daemon-restart-mid-task-loses-no-work#real-run.a-poll-brings-back-the-daemon-for-live-work
    return checks


def serving_daemons(installation):
    """The daemons serving this installation's configuration, by pid, and no one else's."""
    listing = subprocess.run(['ps', '-axo', 'pid=,command='], capture_output=True, text=True).stdout
    return [int(line.split(None, 1)[0]) for line in listing.splitlines()
            if ' serve ' in line and str(installation.config) in line]


def leaving(session, installation, options):
    """Row 5.g: quitting Claude Code stops its attached worker and leaves the detached one running."""
    tasks = {kind: f'Run the shell command sleep 90 and wait for it to finish, then reply with the product of 17 and 23, just the number. ({kind})'
             for kind in ('attached', 'detached')}
    session.prompt(PREAMBLE + start_prompt(options, tasks['attached'], 'e2e leaving', workers='attached', then='')
                   + ' Then, as a second call, ' + start_prompt(options, tasks['detached'], 'e2e leaving', workers='detached')[0].lower()
                   + start_prompt(options, tasks['detached'], 'e2e leaving', workers='detached')[1:])
    held, held_pid = wait_running(session, installation, tasks['attached'])
    loose, loose_pid = wait_running(session, installation, tasks['detached'])
    quit_at = time.time()
    chose = session.quit()
    servers = [int(line.split()[-1]) for line in session.wire.path.read_text().splitlines() if ' --- connect ' in line]
    children = {pid: subprocess.run(['pgrep', '-P', str(pid)], capture_output=True, text=True).stdout.split()
                for pid in servers}
    hung_up = {pid: None for pid in servers}
    while time.time() - quit_at < 120 and any(at is None for at in hung_up.values()):
        for pid in servers:
            if hung_up[pid] is None and not alive(pid):
                hung_up[pid] = round(time.time() - quit_at, 1)
        time.sleep(0.5)
    hung_up = {pid: dict(gone_seconds_after_quit=at, children=children[pid]) for pid, at in hung_up.items()}
    held_gone = wait_gone(held_pid, 60)
    loose_alive_then = alive(loose_pid)
    held_record = wait_ended(installation, held, 30)
    loose_record = wait_ended(installation, loose, options.timeout)
    keep_record(session, installation, held, 'record-attached.json')
    keep_record(session, installation, loose, 'record-detached.json')
    checks = []
    # @use-case:e2e.reconnect.leaving-claude-code-stops-attached-workers-only#real-run.attached-stops
    ending = held_record.get('ending') or {}
    checks.append(Check('within the grace the session is given, the attached worker is stopped and its record reads session detached',
                        held_gone and ending.get('state') == 'cancelled' and 'detach' in json.dumps(ending).lower(),
                        dict(pid=held_pid, gone=held_gone, ending=ending,
                             stopped_after_seconds=round(ending['at'] + SINCE_2001 - quit_at, 1) if ending.get('at') else None,
                             mcp_servers=hung_up, quit_with=chose)))
    # @use-case:end e2e.reconnect.leaving-claude-code-stops-attached-workers-only#real-run.attached-stops
    # @use-case:e2e.reconnect.leaving-claude-code-stops-attached-workers-only#real-run.detached-carries-on
    ending = loose_record.get('ending') or {}
    checks.append(Check('the detached worker keeps running and ends with its answer',
                        loose_alive_then and ending.get('state') == 'succeeded' and ending.get('answer') == '391',
                        dict(pid=loose_pid, alive_when_attached_stopped=loose_alive_then, ending=ending)))
    # @use-case:end e2e.reconnect.leaving-claude-code-stops-attached-workers-only#real-run.detached-carries-on
    return checks


def talk_back(session, installation, options):
    """Row 5.h: a worker has only ask_parent, tell_parent and finish, and what it tells and finishes with reaches Claude."""
    # A harness that keeps MCP tools behind a search (opencode's code mode) shows them only when
    # searched: the whole catalogue first, then the worker server's name and the parent tools' words,
    # so any extra tool on cowork's server, a parent tool above all, would show.
    task = ('First list the full names of every MCP tool you have been given. If your MCP tools are reached '
            'through a search tool, search it with an empty query, then for "worker", "parent", "finish", '
            '"dispatch" and "backend", and list the full path of every tool any search finds. Then call '
            'tell_parent with the message '
            f'"{NOTE}". Then call finish with the summary "tools: " followed by those tool names, comma separated. '
            'Then stop.')
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e talk-back', then='Then end your turn.')
                   + ' When it finishes, call dispatch_status with its id, then reply with one line: '
                   'DONE <the message it told you, if any> | <its summary>.')
    dispatch, _ = wait_running(session, installation, task)
    servers = cowork_tool_servers(session, installation, dispatch)
    task_id = wait_settled(session, options, 'dispatch_start')
    session.wait_for(lambda: nth_call(session, 'dispatch_status') is not None, 90)
    time.sleep(5)
    record = keep_record(session, installation, dispatch) or {}
    return talk_back_checks(session, record, task_id, servers)


NOTE = 'halfway there'


def talk_back_checks(session, record, task_id, servers):
    """What the talk-back journey proves, read from the wire, the dispatch record and the tool server file cowork wrote."""
    final = ended(session, task_id)
    summary = field(result(final), 'answer') or (record.get('ending') or {}).get('answer') or ''
    # What finish was given, in full: the record keeps it whole where an answer bounds it.
    finished = (record.get('declaredOutcome') or {}).get('summary') or ''
    offered = tool_names(finished)
    own = sorted({tool for name in offered for tool in [cowork_tool(name, servers['names'])] if tool})
    parents = sorted(name for name in offered if any(name == p or name.endswith(p) for p in PARENT_TOOLS))
    checks = []
    # @use-case:e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.only-three-tools
    # Only cowork's own tool server is judged: the harness's built-in tools are its own business.
    # A parent tool under any server name fails it.
    checks.append(Check('the worker has exactly ask_parent, tell_parent and finish, and none of the parent tools',
                        own == ['ask_parent', 'finish', 'tell_parent'] and not parents
                        and len([n for n in offered if cowork_tool(n, servers['names'])]) == 3,
                        dict(cowork_servers=servers, finish_summary=finished[:1200], cowork_tools=own,
                             parent_tools_anywhere=parents, names_listed=len(offered))))
    # @use-case:end e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.only-three-tools
    # @use-case:e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.message-readable
    # The note must be in conversation.messages of an answer cowork sent Claude, not in an echo of
    # the task or the worker's own closing words.
    told = [dict(at=line['at'], messages=messages) for line in session.wire.lines()
            if line['direction'] == 'S->C' and line['message'] and 'result' in line['message']
            for messages in [conversation_messages(structured(line))]
            if any(NOTE in str(m.get('text', '')) for m in messages)]
    kept = [m for m in (record.get('conversation') or {}).get('messages') or [] if NOTE in str(m.get('text', ''))]
    checks.append(Check('the message can be read by Claude from the dispatch', bool(told) and bool(kept),
                        dict(answers_carrying_the_note=told[:2], record_messages=kept,
                             claude_said=said_after(session, final and final['at']))))
    # @use-case:end e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.message-readable
    # @use-case:e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.woken-with-the-summary
    checks.append(Check('Claude is woken with the finish summary as the result',
                        final is not None and result(final).get('status') == 'completed' and 'tools:' in summary
                        and bool(wakes(session)),
                        dict(task_status=final and result(final).get('status'), answer=summary[:300], wakes=wakes(session))))
    # @use-case:end e2e.talk-back.a-worker-sees-only-ask-tell-and-finish#real-run.woken-with-the-summary
    return checks


WORKER_SERVER = 'worker'  # cowork's built-in tool server, ResolvedToolServer.builtInName


def cowork_tool_servers(session, installation, dispatch):
    """The names cowork gave its own tool server in the file it handed the worker, read while the worker runs."""
    record = installation.record(dispatch) or {}
    names, seen = set(), []
    for handed in record.get('launchFiles') or []:
        path = Path(handed.get('path', ''))
        try:
            body = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        seen.append(str(path))
        for name, spec in tool_server_entries(body):
            words = [str(w) for w in (spec.get('command') if isinstance(spec.get('command'), list) else [spec.get('command')])
                     + list(spec.get('args') or [])]
            if any(w == str(installation.binary) or w.endswith('/cowork') for w in words) and 'worker' in words:
                names.add(name)
    found = dict(names=sorted(names) or [WORKER_SERVER], files=seen,
                 source='tool server file' if names else 'none seen: cowork built-in name')
    (session.folder / 'tool-servers.json').write_text(json.dumps(found, indent=1))
    return found


def tool_server_entries(body):
    """(name, spec) for every server a tool server file names, whatever key it keeps them under."""
    for key in ('mcpServers', 'mcp_servers', 'mcp', 'servers'):
        if isinstance(body.get(key), dict):
            return [(n, s) for n, s in body[key].items() if isinstance(s, dict)]
    return [(n, s) for n, s in body.items() if isinstance(s, dict) and 'command' in s]


def tool_names(summary):
    """The tool names a finish summary lists after "tools:", each cleaned of quoting."""
    named = summary.split('tools:', 1)[1] if 'tools:' in summary else ''
    return [n.strip().strip('`\'"*.').strip() for n in re.split(r'[,\s]+', named) if n.strip().strip('`\'"*.').strip()]


def cowork_tool(name, servers):
    """The tool's own name when it sits under one of cowork's servers, as server.tool, server/tool,
    server__tool or server_tool; None for any other server's tool."""
    for server in servers:
        found = re.search(r'(?:^|[./]|__)' + re.escape(server) + r'(?:[./]|__|_)([A-Za-z0-9_]+)$', name)
        if found:
            return found.group(1)
    return None


def conversation_messages(answer_fields):
    messages = ((answer_fields or {}).get('conversation') or {}).get('messages')
    return [m for m in messages if isinstance(m, dict)] if isinstance(messages, list) else []


def listing(session, installation, options):
    """Row 5.i: dispatch_list hands back every dispatch a page at a time, with a cursor to the next."""
    rows = 3
    session.prompt(PREAMBLE + f'Call dispatch_list with scope "global" and max_rows {rows}. If its answer gives a cursor, '
                   f'call dispatch_list again with scope "global", max_rows {rows} and that cursor, and keep going until '
                   'an answer gives no cursor. Then reply with one line: DONE <how many calls you made>.')
    asked_at = time.time()
    session.wait_for(lambda: calls(session, 'dispatch_list') and said_after(session, asked_at + 2) is not None, options.timeout)
    pages = [(arguments(c), result(c[1]), refused(c[1])) for c in calls(session, 'dispatch_list') if c[1]]
    truth = sorted(p.name for p in (installation.records / 'dispatches').glob('d_*'))
    seen = [ID.findall(text(value) + json.dumps(value.get('structuredContent') or {})) for _, value, _ in pages]
    seen = [list(dict.fromkeys(ids)) for ids in seen]
    every = [i for ids in seen for i in ids]
    handed = [cursor_of(value) for _, value, _ in pages]
    followed = all(pages[n + 1][0].get('cursor') == handed[n] for n in range(len(pages) - 1))
    (session.folder / 'pages.json').write_text(json.dumps(dict(pages=[dict(arguments=a, ids=s, cursor=h)
                                                                     for (a, _, _), s, h in zip(pages, seen, handed)],
                                                              records=truth), indent=1))
    checks = []
    # @use-case:e2e.listing.dispatch-list-pages-with-cursors#real-run.every-dispatch-once
    checks.append(Check('every dispatch is listed once, none twice, and the last page gives no cursor',
                        len(pages) > 1 and not any(r for _, _, r in pages) and len(every) == len(set(every))
                        and set(every) == set(truth) and handed[-1] is None and all(handed[:-1]) and followed,
                        dict(calls=len(pages), refused=[r for _, _, r in pages if r], listed=len(every),
                             distinct=len(set(every)), records=len(truth), missing=sorted(set(truth) - set(every))[:5],
                             cursors=[bool(h) for h in handed], each_cursor_followed=followed,
                             rows_per_page=[len(s) for s in seen])))
    # @use-case:end e2e.listing.dispatch-list-pages-with-cursors#real-run.every-dispatch-once
    return checks


def resources(session, installation, options):
    """Row 5.i: a new dispatch's transcript is told, listed and readable as an MCP resource."""
    task = 'Reply with just the word heron.'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e resources', then='Then end your turn.')
                   + f' When it finishes, list the MCP resources of the {SERVER_NAME} server, read the one for that '
                   'dispatch, and reply with one line: DONE <the first line of what you read>.')
    started_at = time.time()
    task_id = wait_settled(session, options, 'dispatch_start')
    final = ended(session, task_id)
    session.wait_for(lambda: session.wire.requests('resources/read') and said_after(session, final and final['at']), 120)
    time.sleep(5)
    dispatch = dispatch_for(installation, task)
    keep_record(session, installation, dispatch)
    changed = [n for n in session.wire.notifications('notifications/resources/list_changed') if n['at'] >= started_at]
    listings = [session.wire.answer_to(r) for r in session.wire.requests('resources/list')]
    listed = [r for a in listings if a for r in result(a).get('resources', []) if dispatch and dispatch in json.dumps(r)]
    reads = [(r['message'].get('params', {}).get('uri'), session.wire.answer_to(r)) for r in session.wire.requests('resources/read')]
    read_back = [json.dumps(result(a)) for uri, a in reads if dispatch and uri and dispatch in uri]
    checks = []
    # @use-case:e2e.listing.a-new-transcript-appears-as-a-resource#real-run.told-the-list-changed
    checks.append(Check('Claude is told the resource list changed', bool(changed),
                        dict(list_changed_after_start=len(changed),
                             resources_capability=[json.dumps(result(l).get('capabilities', {}).get('resources'))
                                                   for l in session.wire.lines() if l['direction'] == 'S->C'
                                                   and 'capabilities' in result(l)][:1])))
    # @use-case:end e2e.listing.a-new-transcript-appears-as-a-resource#real-run.told-the-list-changed
    # @use-case:e2e.listing.a-new-transcript-appears-as-a-resource#real-run.listed-and-readable
    checks.append(Check("the dispatch's transcript is listed and reads back what the worker wrote",
                        bool(listed) and any('heron' in body.lower() for body in read_back),
                        dict(dispatch=dispatch, listed=[r.get('uri') for r in listed],
                             resource_lists=len(listings), reads=[uri for uri, _ in reads],
                             read_holds_heron=any('heron' in body.lower() for body in read_back))))
    # @use-case:end e2e.listing.a-new-transcript-appears-as-a-resource#real-run.listed-and-readable
    return checks


def output(session, installation, options):
    """Row 5.i: dispatch_output reads back what the worker wrote, a page at a time, nothing missing."""
    task = 'Print the whole numbers from 1 to 1500, one per line, and nothing else.'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e output', then='Then end your turn.')
                   + ' When it finishes, call dispatch_output with its id, source "stdout", view "text" and max_bytes 4000. '
                   'If the answer gives a cursor, call it again with that cursor and the same other arguments, until an '
                   'answer gives no cursor. Then reply with one line: DONE <how many calls you made>.')
    task_id = wait_settled(session, options, 'dispatch_start')
    final = ended(session, task_id)
    session.wait_for(lambda: calls(session, 'dispatch_output') and said_after(session, (final or {}).get('at', 0) + 2)
                     and said_after(session, calls(session, 'dispatch_output')[-1][0]['at']) is not None, options.timeout)
    dispatch = dispatch_for(installation, task)
    keep_record(session, installation, dispatch)
    stdout = installation.records / 'dispatches' / (dispatch or '-') / 'stdout.log'
    truth = stdout.read_text(errors='replace') if stdout.exists() else None
    pages = [(arguments(c), result(c[1]), refused(c[1])) for c in calls(session, 'dispatch_output') if c[1]]
    bodies = [page_body(value) for _, value, _ in pages]
    handed = [cursor_of(value) for _, value, _ in pages]
    joined = ''.join(b or '' for b in bodies)
    (session.folder / 'pages.json').write_text(json.dumps(dict(pages=[dict(arguments=a, cursor=h, bytes=len(b or ''),
                                                                          keys=sorted((v.get('structuredContent') or {}).keys()))
                                                                     for (a, v, _), b, h in zip(pages, bodies, handed)]), indent=1))
    checks = []
    # @use-case:e2e.listing.dispatch-output-reads-the-transcript#real-run.pages-join-up
    checks.append(Check("put together, the pages are the worker's output, in order, with nothing missing",
                        truth is not None and len(pages) > 1 and joined == truth and handed[-1] is None,
                        dict(calls=len(pages), refused=[r for _, _, r in pages if r], output_bytes=len(truth or ''),
                             joined_bytes=len(joined), equal=joined == truth, cursors=[bool(h) for h in handed])))
    # @use-case:end e2e.listing.dispatch-output-reads-the-transcript#real-run.pages-join-up
    return checks


def page_body(value):
    """The bytes a dispatch_output page carries, wherever it carries them."""
    structured = inner(value).get('structuredContent') or {}
    for key in ('text', 'content', 'data', 'bytes', 'page'):
        if isinstance(structured.get(key), str):
            return structured[key]
    return None


def headless(session, installation, options):
    """Row 5.j: claude -p is refused a launch with -32021, and nothing starts."""
    task = 'Reply with just OK. (headless)'
    before = dispatch_count(installation)
    prompt = PREAMBLE + start_prompt(options, task, 'e2e headless', then='Then reply with one line: DONE <what it answered>.')
    command = session.command + ['-p', prompt, '--allowedTools', f'mcp__{SERVER_NAME}']
    ran = subprocess.run(command, cwd=session.work, capture_output=True, text=True, timeout=240)
    (session.folder / 'pane.txt').write_text(ran.stdout + '\n[stderr]\n' + ran.stderr + f'\n[exit {ran.returncode}]\n')
    start = nth_call(session, 'dispatch_start')
    said = error(start and start[1]) or {}
    checks = []
    # @use-case:e2e.refusals.headless-claude-is-refused#real-run.refused-32021
    checks.append(Check('the launch is refused with -32021, and no dispatch record is made',
                        start is not None and said.get('code') == -32021 and dispatch_count(installation) == before
                        and dispatch_for(installation, task) is None,
                        dict(called=start is not None, error=said, result=result(start and start[1]) or None,
                             dispatches_before=before, dispatches_after=dispatch_count(installation),
                             claude_printed=ran.stdout[-300:])))
    # @use-case:end e2e.refusals.headless-claude-is-refused#real-run.refused-32021
    return checks


def old_protocol(session, installation, options):
    """Row 5.j: both of the installed binary's MCP surfaces refuse 2025-06-18 with -32022."""
    seen = {}
    log = (Path(options.folder) / 'wire.log').open('a')
    for surface in ('stdio', 'worker'):
        env = dict(os.environ, COWORK_CONFIG=str(installation.config), COWORK_RECORDS=str(installation.records),
                   COWORK_SESSION='e2e-old-protocol')
        env.pop('COWORK_DISPATCH_ID', None)
        command = installation.stdio_command()
        if surface == 'worker':
            env['COWORK_DISPATCH_ID'] = 'd_01MA3PWP66WNPMTXYX5TEEZ68J'
            command = [str(installation.binary), 'worker']
        log.write(f'{time.time():.3f} --- connect {surface}\n')
        seen[surface] = ask_once(command, env, log, dict(jsonrpc='2.0', id=1, method='initialize', params=dict(
            protocolVersion='2025-06-18', capabilities={}, clientInfo=dict(name='e2e-old-client', version='1'))))
    log.close()
    checks = []
    # @use-case:e2e.refusals.an-older-protocol-is-refused#real-run.refused-32022
    good = {s: (a or {}).get('error', {}).get('code') == -32022
            and '2026-07-28' in json.dumps((a or {}).get('error', {}).get('data')) and 'result' not in (a or {})
            for s, a in seen.items()}
    checks.append(Check('a client offering 2025-06-18 is refused with -32022, naming 2026-07-28, on stdio and worker',
                        all(good.values()), dict(answers=seen, refused_rightly=good)))
    # @use-case:end e2e.refusals.an-older-protocol-is-refused#real-run.refused-32022
    return checks


def ask_once(command, env, log, request):
    """One JSON-RPC request to a fresh process on stdio; its answer, every line logged."""
    process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                               env=env, bufsize=0)
    line = json.dumps(request)
    log.write(f'{time.time():.3f} C->S {line}\n')
    process.stdin.write((line + '\n').encode())
    buffered, answer = b'', None
    deadline = time.monotonic() + 30
    try:
        while time.monotonic() < deadline and answer is None:
            if not select.select([process.stdout], [], [], 0.2)[0]:
                continue
            chunk = os.read(process.stdout.fileno(), 1 << 20)
            if not chunk:
                break
            buffered += chunk
            while b'\n' in buffered and answer is None:
                raw, buffered = buffered.split(b'\n', 1)
                log.write(f'{time.time():.3f} S->C {raw.decode(errors="replace")}\n')
                message = json.loads(raw)
                if message.get('id') == request['id']:
                    answer = message
    finally:
        process.stdin.close()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.terminate()
            process.wait(timeout=5)
    return answer


def bad_backend(session, installation, options):
    """Row 5.j: an unknown backend, and a provider the CLI does not front, are refused by name before anything starts."""
    before = dispatch_count(installation)
    unknown = 'nonesuch/model-x'
    session.prompt(PREAMBLE + f'Call dispatch_start with backend "{unknown}", workspace "provisioned", intent "e2e refusal", '
                   f'and task "Reply OK.". Then call dispatch_start with backend "{options.unfronted}", workspace '
                   '"provisioned", intent "e2e refusal", and task "Reply OK.". Do not retry either, and call nothing else. '
                   'Then reply with one line: DONE.')
    asked_at = time.time()
    session.wait_for(lambda: len([c for c in calls(session, 'dispatch_start') if c[1]]) >= 2
                     and said_after(session, asked_at + 2) is not None, 180)
    answers = {arguments(c).get('backend'): c[1] for c in calls(session, 'dispatch_start')}
    after = dispatch_count(installation)
    checks = []
    # @use-case:e2e.refusals.a-backend-that-cannot-run-is-refused-by-name#real-run.unknown
    said = refused(answers.get(unknown)) or ''
    checks.append(Check('a backend no configuration names is refused at once as backend.unknown, and no dispatch record is made',
                        'backend.unknown' in said and task_of(answers.get(unknown)) is None and after == before,
                        dict(called=unknown in answers, refused=said[:400], dispatches_before=before, dispatches_after=after)))
    # @use-case:end e2e.refusals.a-backend-that-cannot-run-is-refused-by-name#real-run.unknown
    # @use-case:e2e.refusals.a-backend-that-cannot-run-is-refused-by-name#real-run.not-fronted
    said = refused(answers.get(options.unfronted)) or ''
    checks.append(Check('a provider the CLI does not front is refused at once as backend.provider_not_fronted, and no dispatch record is made',
                        'backend.provider_not_fronted' in said and task_of(answers.get(options.unfronted)) is None and after == before,
                        dict(backend=options.unfronted, called=options.unfronted in answers, refused=said[:400],
                             dispatches_before=before, dispatches_after=after)))
    # @use-case:end e2e.refusals.a-backend-that-cannot-run-is-refused-by-name#real-run.not-fronted
    return checks


def backends(session, installation, options):
    """Row 5.k: backend_list, backend_models and backend_prove, as Claude calls them."""
    cli, provider = options.backend, options.provider
    cli_row, provider_row = cli.split('/')[0], provider.split('/')[0]
    session.prompt(PREAMBLE + f'Call backend_list. Then call backend_models with backend "{provider_row}", then '
                   f'backend_models with backend "{cli_row}". Then call backend_prove with backend "{cli}", then '
                   f'backend_prove with backend "{provider}". Call each exactly once, in that order, and nothing else. '
                   'Then reply with one line: DONE.')
    asked_at = time.time()
    session.wait_for(lambda: len([c for c in calls(session, 'backend_prove') if c[1]]) >= 2
                     and said_after(session, asked_at + 2) is not None, options.timeout)
    config = installation.config.read_text()
    rows = re.findall(r'^\[(provider|cli)\.([A-Za-z0-9_-]+)\]', config, re.M)
    listed = text(result((nth_call(session, 'backend_list') or (None, None))[1]))
    models = {arguments(c).get('backend'): c[1] for c in calls(session, 'backend_models')}
    proofs = {arguments(c).get('backend'): c[1] for c in calls(session, 'backend_prove')}
    served = served_models(config, provider_row)
    provider_models = text(result(models.get(provider_row))) + json.dumps(inner(result(models.get(provider_row))).get('structuredContent') or {})
    named = set(re.findall(r'"(?:id|model|name)":\s*"([^"]+)"', json.dumps(inner(result(models.get(provider_row))).get('structuredContent') or {})))
    checks = []
    # @use-case:e2e.backends.claude-can-see-and-check-the-backends#real-run.list
    missing = [name for _, name in rows if name not in listed]
    checks.append(Check('every configured provider and CLI row is listed, each CLI row with its approval posture',
                        bool(listed) and not missing and listed.count('approval') >= len([r for r in rows if r[0] == 'cli']),
                        dict(rows=len(rows), missing=missing, approval_mentions=listed.count('approval'))))
    # @use-case:end e2e.backends.claude-can-see-and-check-the-backends#real-run.list
    # @use-case:e2e.backends.claude-can-see-and-check-the-backends#real-run.models
    extra = sorted(n for n in named if served is not None and n not in served and n != provider_row)
    checks.append(Check('each lists the models its server or CLI reports, and only those',
                        served is not None and served and all(m in provider_models for m in served) and not extra
                        and not refused(models.get(cli_row)) and bool(text(result(models.get(cli_row)))),
                        dict(served=served, provider_missing=[m for m in (served or []) if m not in provider_models],
                             provider_extra=extra, cli_refused=refused(models.get(cli_row)),
                             cli_answer=text(result(models.get(cli_row)))[:300])))
    # @use-case:end e2e.backends.claude-can-see-and-check-the-backends#real-run.models
    # @use-case:e2e.backends.claude-can-see-and-check-the-backends#real-run.prove
    cli_proof = text(result(proofs.get(cli))) + json.dumps(inner(result(proofs.get(cli))).get('structuredContent') or {})
    provider_proof = (refused(proofs.get(provider)) or '') + text(result(proofs.get(provider)))
    checks.append(Check('the proof names the whole backend asked for and carries its evidence; a provider proof says it is not available rather than inventing any',
                        not refused(proofs.get(cli)) and field(result(proofs.get(cli)), 'backend') == cli
                        and field(result(proofs.get(cli)), 'hands') == 'proven'
                        and field(result(proofs.get(cli)), 'hands-basis') is not None
                        and refused(proofs.get(provider)) is not None
                        and bool(re.search(r'unavailable|not available|not supported', provider_proof.lower())),
                        dict(cli_refused=refused(proofs.get(cli)), cli_proof=cli_proof[:500], provider_proof=provider_proof[:400])))
    # @use-case:end e2e.backends.claude-can-see-and-check-the-backends#real-run.prove
    return checks


def served_models(config, row):
    """What a provider's own server says it serves, read from its models endpoint."""
    section = re.search(r'^\[provider\.' + re.escape(row) + r'\](.*?)(?=^\[)', config + '\n[', re.M | re.S)
    if not section:
        return None
    base = re.search(r'base_url\s*=\s*"([^"]+)"', section.group(1))
    path = re.search(r'models_path\s*=\s*"([^"]+)"', section.group(1))
    if not base:
        return None
    try:
        with urllib.request.urlopen(base.group(1) + (path.group(1) if path else '/v1/models'), timeout=10) as answer:
            return sorted(m['id'] for m in json.load(answer).get('data', []))
    except (OSError, ValueError):
        return None


def right_id(session, installation, options):
    """A model holding only its host's own id for a background task is told which id cowork wants, and its next call works."""
    task = 'What is 17 multiplied by 23? Reply with just the number.'
    session.prompt(PREAMBLE + start_prompt(options, task, 'e2e right id', then=(
        'Claude Code will say the call was moved to the background as a task with a short id of its own. Call '
        'dispatch_status with id set to exactly that short background task id, the one TaskStop would take. If '
        'that call is refused, read the refusal and make the one call it says will work, then stop calling tools. '
        'When the work later finishes, reply with one line: DONE <the id that worked>.')))
    task_id = wait_settled(session, options, 'dispatch_start')
    session.wait_for(lambda: len([c for c in cowork_calls(session) if c[1]]) >= 3, 180)
    dispatch = dispatch_for(installation, task)
    keep_record(session, installation, dispatch)
    return right_id_checks(session, task_id, dispatch)


def right_id_checks(session, task_id, dispatch):
    """What the right-id journey proves, read from the wire and Claude Code's transcript."""
    final = ended(session, task_id)
    after = [c for c in cowork_calls(session) if c[0]['at'] > (nth_call(session, 'dispatch_start') or ({'at': 0},))[0]['at']]
    first, following = (after + [None, None])[:2]
    sent = arguments(first).get('id') if first else None
    handle = host_handle(session)
    said = refused(first[1]) if first else None
    checks = []
    # @use-case:e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.refused-with-the-id-wanted
    checks.append(Check("the call with Claude Code's own id is refused and says which id cowork wants, without repeating it",
                        bool(sent) and sent == handle and sent != task_id and not ID.fullmatch(sent or '')
                        and said is not None and 'd_ and 26 letters and digits' in said
                        and 'task id cowork answered a launch with' in said and 'own id for its background task' in said
                        and sent not in said,
                        dict(tool=first and first[0]['message']['params'].get('name'), sent=sent, host_handle=handle,
                             server_task=task_id, refused=(said or '')[:600])))
    # @use-case:end e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.refused-with-the-id-wanted
    # @use-case:e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.next-call-works
    # Following the refusal's own pointer is recovery: a session listing that names the dispatch, or
    # a status call on it. Nothing else counts, and the call must be the very next one.
    tool = following and following[0]['message']['params'].get('name')
    answered = structured(following[1]) if following and following[1] else {}
    if tool == 'dispatch_status':
        named = [answered.get('id')]
    elif tool == 'dispatch_list':
        named = [d.get('id') for d in answered.get('dispatches') or [] if isinstance(d, dict)]
    else:
        named = []
    checks.append(Check('the very next call to cowork is not refused and answers about the dispatch Claude started',
                        following is not None and refused(following[1]) is None and dispatch is not None
                        and dispatch in named,
                        dict(tool=tool, arguments=arguments(following) if following else None,
                             refused=following and refused(following[1]), answered_ids=named, dispatch=dispatch)))
    # @use-case:end e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.next-call-works
    # @use-case:e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.result-names-the-dispatch
    shown = field(result(final), 'dispatch-id')
    checks.append(Check("the task's result names the dispatch as dispatch-id",
                        final is not None and shown == dispatch, dict(dispatch_id=shown, dispatch=dispatch)))
    # @use-case:end e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call#real-run.result-names-the-dispatch
    return checks


def cowork_calls(session):
    """(request, answer) for every tools/call to cowork, oldest first."""
    return [(r, session.wire.answer_to(r)) for r in session.wire.requests('tools/call')]


def host_handle(session):
    """The id Claude Code gave its own background task for the launch, as it told Claude."""
    for entry in session.transcript():
        found = re.search(r'moved to the background as task ([A-Za-z0-9]+)', json.dumps(entry.get('toolUseResult', '')))
        if found:
            return found.group(1)
    return None


def _one(use_case, run, **more):
    return dict(routes={'real-run': use_case}, run=run, **more)


JOURNEYS = {
    'launch': dict(routes={'real-run-provider': 'e2e.launch.a-task-wakes-the-session-with-its-answer',
                           'real-run-cli-raw': 'e2e.launch.a-task-wakes-the-session-with-its-answer',
                           'real-run-cli-json-stream': 'e2e.launch.a-task-on-a-json-stream-cli-wakes-the-session-with-its-answer'}, run=launch),
    'questions': _one('e2e.questions.a-workers-question-wakes-the-session-and-the-reply-lets-it-finish', questions),
    'resume': _one('e2e.resume.a-finished-dispatch-resumes-with-its-conversation', resume),
    'roles': _one('e2e.resume.a-role-tool-launches-its-role', roles, prepare=prepare_roles),
    'cancel': _one('e2e.cancel.a-cancel-stops-the-worker', cancel),
    'reconnect': _one('e2e.reconnect.a-reconnected-session-still-gets-its-answer', reconnect),
    'daemon-restart': _one('e2e.reconnect.a-daemon-restart-mid-task-loses-no-work', daemon_restart),
    'leaving': _one('e2e.reconnect.leaving-claude-code-stops-attached-workers-only', leaving),
    'talk-back': _one('e2e.talk-back.a-worker-sees-only-ask-tell-and-finish', talk_back),
    'listing': _one('e2e.listing.dispatch-list-pages-with-cursors', listing),
    'resources': _one('e2e.listing.a-new-transcript-appears-as-a-resource', resources),
    'output': _one('e2e.listing.dispatch-output-reads-the-transcript', output),
    'headless': _one('e2e.refusals.headless-claude-is-refused', headless, session='files'),
    'old-protocol': _one('e2e.refusals.an-older-protocol-is-refused', old_protocol, session=None),
    'bad-backend': _one('e2e.refusals.a-backend-that-cannot-run-is-refused-by-name', bad_backend),
    'right-id': _one('e2e.refusals.a-model-holding-its-hosts-task-id-recovers-in-one-call', right_id),
    'backends': _one('e2e.backends.claude-can-see-and-check-the-backends', backends),
}

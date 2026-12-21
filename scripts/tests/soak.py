"""soak: the soak tests, on their own, after the ordinary suites.

The soak's twenty thousand cases share the test process's thread pool with
everything else in it. Run beside the ordinary suites on a three-core runner,
they starved tests with a time limit: a listing test that takes milliseconds
alone hit its one-minute limit twice. So the gate runs the ordinary suites
first with the soak off, and this runs the soak afterwards, alone.

It picks the tests the first run skipped for the soak trait, by exact id, so
nothing ordinary runs twice and nothing soak is left out. Then it folds the
soak run's events into the first run's stream, in place of those skips, so
the one report Use Cases reads gives the soak tests their real verdicts.

    python3 -I scripts/tests/soak.py <the ordinary run's event stream>

Exit 0 only if every picked test ran and none failed.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

SKIPPED_FOR_SOAK = 'soak:'

if len(sys.argv) != 2:
    sys.exit('usage: soak.py <event stream of the ordinary run>')
ordinary = Path(sys.argv[1])
root = Path(__file__).resolve().parents[2]


def records(path):
    # Split on newlines only: splitlines() also breaks at the separators a
    # hostile-bytes test puts inside its JSON strings.
    for line in path.read_text(encoding='utf-8').split('\n'):
        if line.strip():
            yield line, json.loads(line)


def skipped_for_soak(record):
    payload = record['payload']
    return (record['kind'] == 'event' and payload['kind'] == 'testSkipped'
            and any(comment.startswith(SKIPPED_FOR_SOAK) for comment in payload.get('_comments', [])))


if not ordinary.exists():
    sys.exit('soak: the ordinary run wrote no event stream at ' + str(ordinary))
picked = sorted({record['payload']['testID'] for _, record in records(ordinary) if skipped_for_soak(record)})
# A soak that finds nothing to run has not run: the trait's message changed,
# or the first run never wrote its stream. Say so rather than pass.
if not picked:
    sys.exit('soak: the ordinary run skipped no test for the soak trait, so nothing was picked')
print('soak: %d tests' % len(picked), flush=True)

soaked = ordinary.with_name(ordinary.stem + '-soak.jsonl')
soaked.unlink(missing_ok=True)
command = ['swift', 'test', '--experimental-event-stream-output', str(soaked),
           '--experimental-event-stream-version', '0']
for identifier in picked:
    command += ['--filter', '^' + re.escape(identifier) + '$']
status = subprocess.run(command, cwd=root, env=dict(os.environ, COWORK_STRESS='1')).returncode

ran = set()
if soaked.exists():
    for _, record in records(soaked):
        payload = record['payload']
        if record['kind'] == 'event' and payload['kind'] == 'testEnded':
            ran.add(payload['testID'])
missing = [identifier for identifier in picked if identifier not in ran]
for identifier in missing:
    print('soak: never ran: ' + identifier, flush=True)

# The skips go and the soak run's own records follow, so each soak test has
# one outcome in the report: the one it earned.
if soaked.exists():
    kept = [line for line, record in records(ordinary)
            if not (skipped_for_soak(record) and record['payload']['testID'] in ran)]
    ordinary.write_text('\n'.join(kept + [line for line, _ in records(soaked)]) + '\n', encoding='utf-8')
    soaked.unlink()

sys.exit(1 if status or missing else 0)

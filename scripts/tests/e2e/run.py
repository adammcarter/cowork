"""End-to-end journeys: a real Claude Code session against a real cowork install.

  python3 scripts/tests/e2e/run.py <journey> --prefix <dir> --workspace <use-cases root> \
      [--route <route>] [--backend <id>] [--effort low, dropped where the CLI row takes none] [--grant provisioned|null|<path>] \
      [--install] [--config-from <config.toml>] [--claude <Claude Code binary>] [--model haiku] \
      [--evidence <dir>] [--timeout 600] [--plant-failure] [--no-record]

Each journey drives one interactive Claude Code through tmux with what a person
would type, and then reads what happened from the ground: the JSON-RPC lines on
the wire, cowork's dispatch records, the worker's process and Claude Code's own
transcript. The pane is kept as evidence only. Claude Code runs with only this
installation as its MCP server, without the person's own settings, plugins or
hooks (--setting-sources project,local), in one working folder per
installation, so it asks to trust a folder once.

Each check sits inside the validation marker of the route it proves, so a change
to a check makes that route's verdict out of date. A journey's checks become one
verdict for its route through use-cases record: pass when every check passed,
fail when any did not, error when the run broke before it could look. The
verdict goes only to the workspace named by --workspace, never by default to
this checkout, so a real run cannot block a pre-push gate by accident.

--plant-failure adds one check to launch that cannot pass, to prove a failing
check reaches the verdict as failed.

Never pass a prefix inside the person's own cowork folders; the installation
refuses one. Ending a run stops only the tmux server and daemon this run started.
"""
import argparse
import json
from pathlib import Path
import sys
import time

from harness import HarnessError, Installation, Session, record_verdict, verdict
from journeys import JOURNEYS

EVIDENCE = ('checks.json', 'wire.log', 'pane.txt', 'record.json', 'session.jsonl', 'pages.json')


def main():
    options = _arguments()
    journey = JOURNEYS[options.journey]
    routes = journey['routes']
    route = options.route or (next(iter(routes)) if len(routes) == 1 else None)
    if route not in routes:
        sys.exit(f'{options.journey} proves {", ".join(routes)}; pass one of them as --route')
    use_case = routes[route]
    folder = Path(options.evidence) / f'{options.journey}-{route}-{time.strftime("%Y%m%d-%H%M%S")}'
    folder.mkdir(parents=True)
    options.folder = str(folder)
    checks, error, session, installation, started = [], None, None, None, False
    try:
        installation = Installation(options.prefix, options.config_from, options.install)
        if options.effort and not installation.takes_effort(options.backend):
            options.effort = None  # the row would refuse it: invocation.row_takes_no_effort
        if journey.get('prepare'):
            journey['prepare'](installation)
        kind = journey.get('session', 'tmux')
        if kind:
            session = Session(installation, folder, options.claude, options.model)
        if kind == 'tmux':
            started = True
            session.start()
        checks = journey['run'](session, installation, options)
    except HarnessError as failure:
        error = str(failure)
    finally:
        if session and started:
            session.stop()
        if installation:
            stopped = installation.stop_daemon()
            (folder / 'daemon-stop.txt').write_text(stopped.stdout + stopped.stderr)
    status = verdict(checks, error)
    report = dict(use_case=use_case, route=route, status=status, error=error,
                  backend=options.backend, checks=[c.as_dict() for c in checks])
    (folder / 'checks.json').write_text(json.dumps(report, indent=1))
    failed = [c.name for c in checks if not c.passed]
    message = error or (f'{len(checks)} checks passed' if status == 'pass'
                        else f'{len(failed)} of {len(checks)} checks failed: ' + '; '.join(failed))
    print(json.dumps(report, indent=1))
    if not options.no_record:
        recorded = record_verdict(options.workspace, use_case, route, status, f'{options.journey}: {message}',
                                  [folder / name for name in EVIDENCE])
        (folder / 'recorded.txt').write_text(recorded.stdout + recorded.stderr)
        print(recorded.stdout + recorded.stderr)
        if recorded.returncode:
            sys.exit(2)
    sys.exit(0 if status == 'pass' else 1)


def _arguments():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('journey', choices=sorted(JOURNEYS))
    parser.add_argument('--route', help='needed only where a journey proves more than one route')
    parser.add_argument('--backend', default='codex/gpt-5.6-luna', help='the backend a worker runs on')
    parser.add_argument('--effort', default='low')
    parser.add_argument('--grant', default='provisioned',
                        help='the workspace dispatch_start is given: provisioned, null (what a provider backend takes), or a path')
    parser.add_argument('--provider', default='mtplx/mtplx-qwen4-35b-a3b-optimized-quality',
                        help='a provider backend, for the journeys that compare one with a CLI')
    parser.add_argument('--unfronted', default='opencode/qwen/any-model',
                        help='a CLI and a provider it does not front, for the refusal journey')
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


if __name__ == '__main__':
    main()

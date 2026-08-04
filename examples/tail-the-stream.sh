#!/bin/sh
# The event stream is a public contract with no API (ADR 001): any plugin and any
# agent may watch it by tailing it. This script IS that claim, executable.
#
# It uses no cowork command except `--path`, which exists precisely so the stream's
# location and rotation stay implementation details. Everything else here is `tail`,
# `grep` and a JSON reader — which is the whole point: `cowork watch` is not
# privileged, and anything it does you can do.
#
#   ./examples/tail-the-stream.sh                 follow every event
#   ./examples/tail-the-stream.sh s_claude_a91c   follow one session's whole tree
#   ./examples/tail-the-stream.sh j_7f3a          follow one dispatch
#
# THE SCHEMA, in full, so you never have to read cowork's source to consume it:
#
#   {"v":1,"ts":"2026-07-27T01:16:27Z","id":"j_DE91B524","parent":"s_claude_a91c",
#    "root":"s_claude_a91c","backend":"codex-sol","event":"started",
#    "workspace":"/repo","detail":"...","log":"/…/jobs/j_DE91B524/live.log"}
#
#   v          schema version. Bumped only for a BREAKING change. New optional
#              fields are additive and do NOT bump it — ignore keys you do not know.
#   ts         whole seconds, UTC. Two events routinely share one. It is a stamp,
#              not an ordering: FILE ORDER is the ordering.
#   id         the dispatch. Opaque; it means nothing but itself.
#   parent     who fired this dispatch — a session id, or another dispatch's id
#              when a worker dispatched. Filter on this for one caller's DIRECT
#              children.
#   root       whose work this is, at the top of the chain. Filter on this to see
#              one session's whole tree, however deeply nested. This is the filter
#              a monitor wants.
#   backend    the configured backend id.
#   event      the lifecycle event. The vocabulary is OPEN: queued, started,
#              running, awaiting_input, succeeded, failed, cancelled, timed_out,
#              needs_input, blocked and containment_fault all occur today, and more
#              may be added. Treat an unrecognised kind as information, not as an
#              error — do not switch over a closed set.
#   detail     optional, free text. Truncated (and it says so) if the whole line
#              would exceed PIPE_BUF, because a line over 4096 bytes loses the
#              atomicity that lets every orchestrator share one file with no lock.
#   workspace  optional; "none applied" when the dispatch was granted no directory.
#   log        optional; where that dispatch's LIVE transcript is. Follow it to see
#              what a worker is doing while it runs. It is a POINTER so you never
#              have to know cowork's store layout.
#
#   s_unknown  means "cowork could not identify a host session". It is not a
#              session and must never GROUP: two unattributed dispatches are not
#              one session's work.
set -eu

FILTER="${1:-}"
STREAM="$(cowork watch --path)"

# The file may not exist until the first dispatch on this machine.
[ -f "$STREAM" ] || : > "$STREAM"

printf 'tailing %s' "$STREAM"
[ -n "$FILTER" ] && printf ' filtered by %s' "$FILTER"
printf '\n'

tail -n 20 -f "$STREAM" | while IFS= read -r line; do
    case "$line" in '') continue ;; esac

    # A consumer with no JSON tool at all can still filter usefully, because every
    # attribution is a distinct token.
    if [ -n "$FILTER" ]; then
        case "$line" in
            *"\"root\":\"$FILTER\""*) ;;
            *"\"id\":\"$FILTER\""*) ;;
            *) continue ;;
        esac
    fi

    if command -v python3 >/dev/null 2>&1; then
        printf '%s\n' "$line" | python3 -c '
import json, sys
for raw in sys.stdin:
    raw = raw.strip()
    if not raw:
        continue
    try:
        e = json.loads(raw)
    except ValueError:
        # Report it. A consumer that silently drops a line it cannot read cannot
        # tell "nothing happened" from "I could not read what happened".
        print("  ?? unreadable line: %s" % raw[:120]); continue
    if e.get("v") != 1:
        print("  ?? schema v=%s, newer than this script reads" % e.get("v")); continue
    row = "%s  %-11s %-12s %s" % (e["ts"], e["id"], e["event"], e["backend"])
    if e.get("root") != e.get("parent"):
        row += "  (nested under %s, session %s)" % (e["parent"], e["root"])
    if e.get("detail"):
        row += "  %s" % e["detail"]
    print(row)
    if e.get("event") == "started" and e.get("log"):
        print("     live transcript: tail -f %s" % e["log"])
'
    else
        printf '%s\n' "$line"
    fi
done

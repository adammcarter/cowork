#!/usr/bin/env bash
# unfinished-tests: what a swift test event stream says about a run that did
# not finish. Prints how long ago the stream last said anything, the tests
# that started and never ended with how long ago each started, then the
# slowest tests that did end. Bounded, so it is safe to call from a CI log step.
#
#   scripts/tests/unfinished-tests.sh [report.jsonl ...]
#
# With no arguments it reads what a run in progress or killed left behind:
# swift test writes each test product's stream to its own file under
# $TMPDIR/swiftpm-test-output-*/ and joins them into the report only when every
# product has finished, so a run cut short has no report, only those. Without
# them it reads the newest finished run's report under .use-cases/runs/. A
# stream cut off mid-line is read up to its last whole line.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

reports=("$@")
if [[ ${#reports[@]} -eq 0 ]]; then
  for report in "${TMPDIR:-/tmp}"/swiftpm-test-output-*/event-stream-*.jsonl; do
    [[ -f "$report" ]] && reports+=("$report")
  done
fi
if [[ ${#reports[@]} -eq 0 ]]; then
  newest="$(ls -td .use-cases/runs/*/reports/swift-tests/ 2>/dev/null | head -1)"
  if [[ -n "$newest" ]]; then
    for report in "$newest"*.jsonl; do
      [[ -f "$report" ]] && reports+=("$report")
    done
  fi
fi
if [[ ${#reports[@]} -eq 0 ]]; then
  echo "unfinished-tests: no swift-tests event stream found"
  exit 0
fi

# Functions only: a suite that never ended is just the suite around one of
# these. Times are seconds, from the stream's own instants.
cat "${reports[@]}" | jq -nrR '
  [inputs | fromjson? | select(type == "object")] as $all
  | ($all | map(select(.kind == "test") | .payload) | map({key: .id, value: .}) | from_entries) as $tests
  | ($all | map(select(.kind == "event") | .payload)) as $events
  | ($events | map(.instant.since1970) | max // 0) as $last
  | ($events | map(select(.kind == "testStarted")) | map({key: .testID, value: .instant.since1970}) | from_entries) as $started
  | ($events | map(select(.kind == "testEnded")) | map({key: .testID, value: .instant.since1970}) | from_entries) as $ended
  | def name($id): ($tests[$id] // {}) as $t
      | ($t.sourceLocation.fileID // $id) + ":" + (($t.sourceLocation.line // 0) | tostring)
        + "  " + ($t.displayName // $t.name // $id);
    def function($id): ($tests[$id].kind // "function") == "function";
    ($started | to_entries | map(select(function(.key) and ($ended[.key] == null)))
      | map({id: .key, secs: (now - .value)}) | sort_by(-.secs)) as $open
  | ($started | to_entries | map(select(function(.key) and ($ended[.key] != null)))
      | map({id: .key, secs: ($ended[.key] - .value)}) | sort_by(-.secs)) as $done
  | "last event: \(now - $last | floor)s ago",
    "started and never ended: \($open | length) (seconds since each started)",
    ($open[:25][] | "  \(.secs | floor | tostring | (" " * (6 - length)) + .)s  \(name(.id))"),
    "slowest that ended (of \($done | length)):",
    ($done[:15][] | "  \(.secs * 10 | floor / 10 | tostring | (" " * (6 - length)) + .)s  \(name(.id))")
'

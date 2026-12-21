#!/usr/bin/env bash
# journeys: every real-binary journey script, against the binary just built.
#
# These carry the proofs swift test no longer does: the real cowork and its
# daemon over real stdio, real child processes, the installer's rename. Each
# runs with HOME pointed at a temporary folder of its own (the scripts keep
# configuration, records and daemon state under /tmp too), so nothing here can
# read or write ~/.cowork. Each use-case route a journey proves gets a verdict
# recorded: pass when every run of it passed.
#
# They run side by side, but no more at once than the machine has cores: all
# thirty-odd together on a three-core runner left each one's daemon too little
# time to answer inside the journey's own deadlines.
#
#   scripts/tests/journeys.sh                         exit 0 only if every journey is green
#   COWORK_JOURNEYS_AT_ONCE=4 scripts/tests/journeys.sh   at most four at a time
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$root"

# <name> | <script and arguments> | <use case> <route>, ... (empty: no route)
journeys=(
  "real-stdio|real-stdio-journey.py|binary.journey.real-stdio-dispatch real-binary"
  "versions-stdio|surface-versions-journey.py stdio|binary.journey.older-protocols-are-refused-on-every-surface real-binary"
  "versions-worker|surface-versions-journey.py worker|binary.journey.older-protocols-are-refused-on-every-surface real-binary"
  "identity-warnings|binary-identity-journey.py warnings|backends.surface2.capability-warnings real-binary"
  "identity-attachment|binary-identity-journey.py attachment|tools.surface2.attachment-provenance real-binary"
  "probe-hangup|stdio-probe-journey.py hangup|tools.sdk-session.a-worker-talks-back-through-the-sdk-as-the-dispatch-its-environment-names real-process,conversations.stdin.a-report-survives-the-harness-hanging-up real-process"
  "probe-pair|stdio-probe-journey.py pair|tools.session.disconnect-closes-one-session real-process"
  "probe-diagnostics|stdio-probe-journey.py diagnostics|tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line real-process"
  "install-rename|install-rename-journey.py|binary.install.installs-separate-binary real-installer"
  "drivers-journal|drivers-journey.py journal|conversations.drivers.journal-seals-the-turn real-binary"
  "drivers-acp|drivers-journey.py acp|conversations.drivers.acp-exchanges-correlated-turns real-binary,workers.launch.the-denial-rule-precedes-every-workers-prose real-binary,workers.tool-servers.an-acp-session-is-handed-the-talk-back-server real-binary"
  "drivers-closed|drivers-journey.py closed|workers.process.what-the-child-left-unread-is-counted-when-it-ends real-binary"
  "drivers-resume|drivers-journey.py resume|conversations.drivers.process-per-turn-resumes-the-handle real-binary"
  "stop-signal|stop-signal-journey.py|daemon.departure.a-stop-ends-every-worker-and-orphans-none real-signal"
  "detached-crash|detached-journey.py crash|daemon.inheritance.detached-transcripts-survive-owner-death real-daemon"
  "detached-stop|detached-journey.py stop|daemon.inheritance.detached-transcripts-survive-owner-death real-daemon"
  # The same crash and takeover again, twice, each over a records root of its own.
  "detached-crash-again|detached-journey.py crash|daemon.inheritance.detached-transcripts-survive-owner-death real-daemon"
  "detached-crash-third|detached-journey.py crash|daemon.inheritance.detached-transcripts-survive-owner-death real-daemon"
  "daemon-escalation|daemon-journey.py escalation|workers.process.stopping-ends-the-process-group real-process"
  "daemon-stop|daemon-journey.py stop|daemon.departure.a-stop-ends-every-worker-and-orphans-none real-daemon"
  "daemon-escalation-adopted|daemon-journey.py escalation-adopted|daemon.inheritance.adopted-workers-are-observed-and-stopped real-daemon,daemon.inheritance.detached-transcripts-survive-owner-death real-daemon"
  "daemon-retention|daemon-journey.py retention|daemon.configuration.configured-retention-trims-real-worker-output real-daemon,daemon.retention.the-age-sweep-runs-at-every-seal real-daemon,daemon.inheritance.the-age-sweep-runs-once-at-startup real-daemon"
  "daemon-config|daemon-journey.py config|daemon.configuration.the-file-is-reread-for-every-session real-daemon,daemon.configuration.a-file-that-will-not-load-leaves-the-last-good-standing real-daemon,daemon.configuration.the-session-is-told-the-file-would-not-load real-daemon,daemon.configuration.an-attached-session-is-told-its-file-has-changed real-daemon"
  "daemon-crash|daemon-journey.py crash|daemon.departure.a-daemon-that-died-is-reconciled-by-the-next real-daemon"
  "daemon-orphaned|daemon-journey.py orphaned|daemon.inheritance.an-orphaned-attached-worker-is-stopped-at-once real-daemon"
  "daemon-adopted-status|daemon-journey.py adopted-status|daemon.inheritance.adopted-workers-are-observed-and-stopped real-daemon"
  "daemon-refused|daemon-journey.py refused|daemon.detachment.the-serving-note-goes-with-the-daemon real-daemon"
  "daemon-chdir|daemon-journey.py chdir|daemon.detachment.it-leaves-the-directory-it-was-started-in real-daemon,daemon.detachment.the-starting-terminal-takes-nothing-with-it real-daemon,daemon.detachment.it-gets-a-session-of-its-own real-daemon"
  "process-twenty|process-journey.py twenty|workers.process.the-pid-is-the-childs-and-many-run-at-once real-process,workers.launch.many-launches-at-once-keep-their-records-apart real-process"
  "process-argv-env|process-journey.py argv-env|workers.process.the-program-gets-exactly-what-was-specified real-process"
  "process-group-exit|process-journey.py group-exit|workers.process.an-exit-ends-the-process-group real-process,workers.process.descendant-pipes-have-a-drain-bound real-process"
  "process-group-cancel|process-journey.py group-cancel|workers.process.stopping-ends-the-process-group real-process"
  "process-waiters|process-journey.py waiters|wire.readiness.one-loop-serves-every-descriptor real-process"
  "process-stdin|process-journey.py stdin|workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly real-process,workers.process.stdin-is-fed-whole-and-closed real-process"
  "process-replaced|process-journey.py replaced|workers.launch.a-replaced-executable-is-refused-before-the-spawn real-process"
  "process-planted|process-journey.py planted|workers.launch.a-workspace-cannot-choose-which-program-runs real-process"
)

# Every *-journey.py must be in the table: a new one cannot be left out.
for script in scripts/tests/*-journey.py; do
  name="$(basename "$script")"
  if ! printf '%s\n' "${journeys[@]}" | grep -q "|$name"; then
    echo "journeys: $name is not in scripts/tests/journeys.sh" >&2
    exit 1
  fi
done

swift build --product cowork >/dev/null && swift build --product MCPProbe >/dev/null || {
  echo "journeys: the cowork and MCPProbe products did not build" >&2
  exit 1
}

cores="$(sysctl -n hw.logicalcpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
at_once="${COWORK_JOURNEYS_AT_ONCE:-$cores}"
if ! [[ "$at_once" =~ ^[1-9][0-9]*$ ]]; then
  echo "journeys: COWORK_JOURNEYS_AT_ONCE must be a whole number above zero, not '$at_once'" >&2
  exit 1
fi

logs="${TMPDIR:-/tmp}/cowork-journeys-$$"
mkdir -p "$logs"
pids=()
for entry in "${journeys[@]}"; do
  IFS='|' read -r name command _ <<<"$entry"
  # Bash 3.2 has no `wait -n`: poll the running jobs until a slot is free.
  # A journey that has ended keeps its status until the wait below reads it.
  while (( $(jobs -rp | wc -l) >= at_once )); do
    sleep 0.2
  done
  home="$(mktemp -d /tmp/cjhome-XXXXXX)"
  # shellcheck disable=SC2086
  ( HOME="$home" python3 -I scripts/tests/$command >"$logs/$name.log" 2>&1
    status=$?; rm -rf "$home"; exit $status ) &
  pids+=("$!")
done

# Plain arrays and newline lists only: a runner's /usr/bin/env bash is macOS's
# bash 3.2, which has no associative arrays and calls an empty array unbound
# under set -u. Each route is written once per journey that proves it, with
# that journey's result; a route fails when any of its lines does.
failed=()
proven=""
for index in "${!journeys[@]}"; do
  IFS='|' read -r name _ proves <<<"${journeys[$index]}"
  result=pass
  if wait "${pids[$index]}"; then
    printf '  ok    %s\n' "$name"
  else
    printf '  FAIL  %s   %s\n' "$name" "$logs/$name.log"
    failed+=("$name")
    result=fail
  fi
  IFS=',' read -ra pairs <<<"$proves"
  for pair in ${pairs[@]+"${pairs[@]}"}; do
    [[ -z "$pair" ]] && continue
    proven+="$pair|$result"$'\n'
  done
done

if command -v use-cases >/dev/null 2>&1; then
  while IFS= read -r pair; do
    [[ -z "$pair" ]] && continue
    read -r case route <<<"$pair"
    status=pass
    grep -qxF "$pair|fail" <<<"$proven" && status=fail
    use-cases record --quiet "$case" "$route" "$status" "scripts/tests/journeys.sh" >/dev/null 2>&1 \
      || { echo "journeys: could not record $case $route" >&2; failed+=("record $case"); }
  done < <(printf '%s' "$proven" | cut -d'|' -f1 | sort -u)
fi

if [[ ${#failed[@]} -eq 0 ]]; then
  rm -rf "$logs"
  echo "journeys: green"
else
  echo "journeys: RED — ${failed[*]}"
  exit 1
fi

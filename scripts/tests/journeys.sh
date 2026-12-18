#!/usr/bin/env bash
# journeys: every real-binary journey script, against the binary just built.
#
# These carry the proofs swift test no longer does: the real cowork and its
# daemon over real stdio, real child processes, the installer's rename. Each
# runs in parallel with HOME pointed at a temporary folder of its own (the
# scripts keep configuration, records and daemon state under /tmp too), so
# nothing here can read or write ~/.cowork. Each use-case route a journey
# proves gets a verdict recorded: pass when every run of it passed.
#
#   scripts/tests/journeys.sh     exit 0 only if every journey is green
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
  "identity-history|binary-identity-journey.py history|binary.surface2.legacy-history real-binary"
  "probe-hangup|stdio-probe-journey.py hangup|tools.sdk-session.the-worker-surface-answers-through-the-sdk-as-the-hand-rolled-server-does real-process,conversations.stdin.a-report-survives-the-harness-hanging-up real-process"
  "probe-pair|stdio-probe-journey.py pair|tools.session.disconnect-closes-one-session real-process"
  "probe-diagnostics|stdio-probe-journey.py diagnostics|tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line real-process"
  "role-refusal|role-refusal-journey.py|tools.sdk-session.diagnostics-reach-stderr-and-the-task-status-line real-binary"
  "install-rename|install-rename-journey.py|binary.install.installs-separate-binary real-installer"
  "detached-crash|detached-journey.py crash|"
  "detached-stop|detached-journey.py stop|"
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

logs="${TMPDIR:-/tmp}/cowork-journeys-$$"
mkdir -p "$logs"
pids=()
for entry in "${journeys[@]}"; do
  IFS='|' read -r name command _ <<<"$entry"
  home="$(mktemp -d /tmp/cjhome-XXXXXX)"
  # shellcheck disable=SC2086
  ( HOME="$home" python3 -I scripts/tests/$command >"$logs/$name.log" 2>&1
    status=$?; rm -rf "$home"; exit $status ) &
  pids+=("$!")
done

failed=()
declare -A route_failed=()
declare -A routes=()
for index in "${!journeys[@]}"; do
  IFS='|' read -r name _ proves <<<"${journeys[$index]}"
  if wait "${pids[$index]}"; then
    printf '  ok    %s\n' "$name"
  else
    printf '  FAIL  %s   %s\n' "$name" "$logs/$name.log"
    failed+=("$name")
  fi
  IFS=',' read -ra pairs <<<"$proves"
  for pair in "${pairs[@]}"; do
    [[ -z "$pair" ]] && continue
    routes["$pair"]=1
    [[ " ${failed[*]} " == *" $name "* ]] && route_failed["$pair"]=1
  done
done

if command -v use-cases >/dev/null 2>&1; then
  for pair in "${!routes[@]}"; do
    read -r case route <<<"$pair"
    status=pass
    [[ -n "${route_failed[$pair]:-}" ]] && status=fail
    use-cases record --quiet "$case" "$route" "$status" "scripts/tests/journeys.sh" >/dev/null 2>&1 \
      || { echo "journeys: could not record $case $route" >&2; failed+=("record $case"); }
  done
fi

if [[ ${#failed[@]} -eq 0 ]]; then
  rm -rf "$logs"
  echo "journeys: green"
else
  echo "journeys: RED — ${failed[*]}"
  exit 1
fi

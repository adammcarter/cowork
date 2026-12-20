#!/usr/bin/env bash
# stall-watchdog: names the threads of a test run that has stopped, then stops it.
#
# A stuck swift test said nothing until the step's thirty-minute limit, and the
# process that knew why died with the runner. This runs beside the gate: while
# a test process is alive and no test event stream has grown for
# COWORK_STALL_SECONDS (120 by default), it samples that process for ten
# seconds, keeps the sample under .use-cases/runs/stall/ (uploaded with the
# rest on failure), prints the frames each thread is blocked in, and kills the
# test process so the gate fails in minutes.
#
#   scripts/tests/stall-watchdog.sh <pid to outlive> &
#
# Only test processes descended from that pid are watched. It ends when the pid it was given ends, after a stop, or after
# COWORK_STALL_LIFETIME seconds (3600). A healthy run never goes quiet that
# long: the slowest test on the runner takes under forty seconds, and every
# test that starts or ends writes to the stream. Bash 3.2: macOS's own.
set -u

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
watched="${1:?usage: stall-watchdog.sh <pid to outlive>}"
quiet="${COWORK_STALL_SECONDS:-120}"
every="${COWORK_STALL_POLL:-10}"
lifetime="${COWORK_STALL_LIFETIME:-3600}"
out="$root/.use-cases/runs/stall"

# The test processes started under the watched pid: SwiftPM's helper that
# loads the test bundle, or xctest. Only its own descendants, so a test run
# elsewhere on the machine is never sampled or stopped.
test_pids() {
  ps -axo pid=,ppid=,comm= | awk -v root="$watched" '
    { parent[$1] = $2; name[$1] = $3 }
    END {
      for (pid in parent) {
        if (name[pid] !~ /(swiftpm-testing|xctest)/) continue
        for (up = parent[pid]; up > 1; up = parent[up]) if (up == root) { print pid; break }
      }
    }'
}

# Bytes written so far to every stream a running swift test writes: each
# product's own under TMPDIR, and the report the gate names under .use-cases.
stream_bytes() {
  local total=0 size file
  for file in "${TMPDIR:-/tmp}"/swiftpm-test-output-*/*.jsonl \
    "$root"/.use-cases/runs/*/reports/swift-tests/*.jsonl; do
    [ -f "$file" ] || continue
    size="$(wc -c <"$file" | tr -d ' ')"
    total=$((total + size))
  done
  echo "$total"
}

# A thread's innermost frames, from sample's call graph: each leaf of the
# tree with the frames above it, closest first, identical stacks once.
blocked_frames() {
  awk '
    /^Call graph:/ { inside = 1; next }
    inside && (/^Total number in stack/ || /^$/) { inside = 0 }
    !inside { next }
    {
      match($0, /[0-9]/)
      depth = RSTART
      text = substr($0, RSTART)
      sub(/^[0-9]+ /, "", text)
      sub(/ +\[0x[0-9a-f,]+\]/, "", text)
      if (pending && depth <= lastdepth) emit()
      if (depth <= 5) { thread = text; top = 0; next }
      while (top > 0 && depths[top] >= depth) top--
      top++; depths[top] = depth; frames[top] = text
      lastdepth = depth; pending = 1
    }
    function emit(   i, stack, n) {
      stack = ""; n = 0
      for (i = top; i >= 1 && n < 14; i--) { stack = stack "      " frames[i] "\n"; n++ }
      if (!(stack in count)) { order[++stacks] = stack; first[stack] = thread }
      count[stack]++
      pending = 0
    }
    END {
      if (pending) emit()
      for (i = 1; i <= stacks; i++)
        printf "  %d thread(s), first %s\n%s", count[order[i]], first[order[i]], order[i]
    }
  ' "$1"
}

started=$SECONDS
last_bytes=-1
last_change=$SECONDS
while kill -0 "$watched" 2>/dev/null; do
  [ $((SECONDS - started)) -ge "$lifetime" ] && exit 0
  sleep "$every"
  pids="$(test_pids)"
  bytes="$(stream_bytes)"
  if [ -z "$pids" ] || [ "$bytes" != "$last_bytes" ]; then
    last_bytes="$bytes"
    last_change=$SECONDS
    continue
  fi
  [ $((SECONDS - last_change)) -lt "$quiet" ] && continue

  echo "stall-watchdog: no test event for $((SECONDS - last_change))s; sampling $(tr '\n' ' ' <<<"$pids")"
  mkdir -p "$out"
  for pid in $pids; do
    sample "$pid" 10 -file "$out/sample-$pid.txt" >/dev/null 2>&1
  done
  for pid in $pids; do
    echo "───────── blocked frames of $pid ($(ps -o comm= -p "$pid" 2>/dev/null))"
    if [ -f "$out/sample-$pid.txt" ]; then
      blocked_frames "$out/sample-$pid.txt" | head -600
    else
      echo "  sample wrote nothing"
    fi
    kill -9 "$pid" 2>/dev/null
  done
  echo "stall-watchdog: stopped the test process; samples under $out"
  exit 0
done

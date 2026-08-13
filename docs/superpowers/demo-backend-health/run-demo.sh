#!/bin/bash
# Backend health demo — one capabilities call, three real local endpoints.
set -u
CANARY=/tmp/cowork-must-not-exist
[ ! -e "$CANARY" ] || { echo "CANARY PRESENT BEFORE DEMO - ABORT"; exit 1; }

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="/Users/adamcarter/repos/cowork-v2-backend-health/.build/release/cowork"
STAGE="/Users/adamcarter/repos/cowork-v2-backend-health/.build/demo-stage"
rm -rf "$STAGE"; mkdir -p "$STAGE/records"

LIVE_PORT=${1:-62999}; REFUSED_PORT=${2:-63000}; HANG_PORT=${3:-63001}; HANG2_PORT=${4:-63002}
cleanup() {
  touch "$STAGE/halt"
  pkill -f "nc -l 127.0.0.1 $LIVE_PORT" 2>/dev/null
  pkill -f "nc -l 127.0.0.1 $HANG_PORT" 2>/dev/null
  pkill -f "nc -l 127.0.0.1 $HANG2_PORT" 2>/dev/null
}
trap cleanup EXIT

BODY='{"data":[]}'
printf 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "${#BODY}" "$BODY" > "$STAGE/live-response.http"
: > "$STAGE/live-request.log"
( { n=0
    until [ -s "$STAGE/live-request.log" ] || [ -f "$STAGE/halt" ] || [ $n -ge 600 ]; do sleep 0.1; n=$((n+1)); done
    cat "$STAGE/live-response.http"; } | nc -l 127.0.0.1 "$LIVE_PORT" >> "$STAGE/live-request.log" ) &
( { n=0; while [ ! -f "$STAGE/halt" ] && [ $n -lt 120 ]; do sleep 0.1; n=$((n+1)); done; } \
    | nc -l 127.0.0.1 "$HANG_PORT" >> "$STAGE/hang-request.log" ) &
( { n=0; while [ ! -f "$STAGE/halt" ] && [ $n -lt 120 ]; do sleep 0.1; n=$((n+1)); done; } \
    | nc -l 127.0.0.1 "$HANG2_PORT" >> "$STAGE/hang2-request.log" ) &
sleep 0.5

cat > "$STAGE/config.toml" <<EOF
[provider.live]
base_url = "http://127.0.0.1:$LIVE_PORT"
kind = "openai_compatible"

[provider.refused]
base_url = "http://127.0.0.1:$REFUSED_PORT"
kind = "openai_compatible"

[provider.hanging]
base_url = "http://127.0.0.1:$HANG_PORT"
kind = "openai_compatible"

[provider.hanging2]
base_url = "http://127.0.0.1:$HANG2_PORT"
kind = "openai_compatible"

[provider.locked]
base_url = "http://127.0.0.1:$REFUSED_PORT"
kind = "openai_compatible"
credential = "env:DEMO_KEY_NOBODY_SET"

[provider.pathless]
base_url = "http://user:secret-DEMO-77@127.0.0.1/path#frag"
kind = "anthropic"
EOF

echo "== one capabilities call: live:$LIVE_PORT  refused:$REFUSED_PORT  hanging:$HANG_PORT,$HANG2_PORT =="
python3 "$DEMO_DIR/drive.py" "$BIN" "$STAGE/config.toml" "$STAGE/records"
status=$?

echo "== live stub saw: =="
head -1 "$STAGE/live-request.log" 2>/dev/null || echo "(nothing)"
[ ! -e "$CANARY" ] || { echo "CANARY PRESENT AFTER DEMO"; exit 1; }
echo "== canary absent before and after =="
exit $status

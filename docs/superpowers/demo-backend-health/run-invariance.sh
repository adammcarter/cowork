#!/bin/bash
# Invariance demo — two capabilities calls inside ONE server process.
# The live stub answers exactly one probe and exits, so call 2 finds the
# endpoint gone: reachability flips, configuration must not.
set -u
CANARY=/tmp/cowork-must-not-exist
[ ! -e "$CANARY" ] || { echo "CANARY PRESENT BEFORE DEMO - ABORT"; exit 1; }

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN="/Users/adamcarter/repos/cowork-v2-backend-health/.build/release/cowork"
STAGE="/Users/adamcarter/repos/cowork-v2-backend-health/.build/demo-stage-invariance"
rm -rf "$STAGE"; mkdir -p "$STAGE/records"

LIVE_PORT=${1:-62999}
cleanup() {
  touch "$STAGE/halt"
  pkill -f "nc -l 127.0.0.1 $LIVE_PORT" 2>/dev/null
}
trap cleanup EXIT

BODY='{"data":[]}'
printf 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s' "${#BODY}" "$BODY" > "$STAGE/live-response.http"
: > "$STAGE/live-request.log"
( { n=0
    until [ -s "$STAGE/live-request.log" ] || [ -f "$STAGE/halt" ] || [ $n -ge 600 ]; do sleep 0.1; n=$((n+1)); done
    cat "$STAGE/live-response.http"; } | nc -l 127.0.0.1 "$LIVE_PORT" >> "$STAGE/live-request.log" ) &
sleep 0.5

cat > "$STAGE/config.toml" <<EOF
[provider.live]
base_url = "http://127.0.0.1:$LIVE_PORT"
kind = "openai_compatible"
EOF

echo "== two capabilities calls, one server, stub torn down in between =="
python3 "$DEMO_DIR/drive-two-calls.py" "$BIN" "$STAGE/config.toml" "$STAGE/records"
status=$?

[ ! -e "$CANARY" ] || { echo "CANARY PRESENT AFTER DEMO"; exit 1; }
echo "== canary absent before and after =="
exit $status

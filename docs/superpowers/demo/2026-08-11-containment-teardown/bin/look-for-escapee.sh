#!/bin/bash
# Looks for the escapee by the marker baked into its command line. The marker
# lives in this FILE, and is never passed as an argument, so the probe cannot
# match itself. It is a fixed literal, agreed with stage.py, which bakes the
# same string into the escapee's command line.
pids=$(pgrep -f "cowork-demo-escapee")
if [ -z "$pids" ]; then
  echo "no escapee process found"
else
  for p in $pids; do
    ps -o pid=,pgid=,ppid= -p "$p" \
      | awk '{printf "escapee ALIVE  pid=%s  pgid=%s  ppid=%s\n", $1, $2, $3}'
  done
fi

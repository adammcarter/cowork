#!/bin/bash
# Reports whether each named worker is still running. Pid files only -- never
# a pattern kill, never a guess.
for file in "$@"; do
  label=$(basename "$file" .pid)
  if [ ! -f "$file" ]; then echo "$label: no pid recorded yet"; continue; fi
  pid=$(< "$file")
  if kill -0 "$pid" 2>/dev/null; then
    ps -o pid=,ppid= -p "$pid" \
      | awk -v l="$label" '{printf "%s: pid=%s  ppid=%s  ALIVE\n", l, $1, $2}'
  else
    echo "$label: pid=$pid  gone"
  fi
done

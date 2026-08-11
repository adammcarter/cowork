#!/bin/bash
# Removes an orphan a card deliberately created. By pid, from the file the
# fixture worker wrote -- never a pattern kill.
for file in "$@"; do
  [ -f "$file" ] || { echo "nothing to clean up for $(basename "$file")"; continue; }
  pid=$(< "$file")
  if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null && echo "orphan pid=$pid removed"
  else echo "orphan pid=$pid already gone"; fi
  rm -f "$file"
done

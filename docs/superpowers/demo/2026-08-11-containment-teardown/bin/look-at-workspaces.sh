#!/bin/bash
# The provisioned directories cowork is holding under a records root.
root="$1/workspaces"
[ -d "$root" ] || { echo "no workspaces root yet"; exit 0; }
found=0
for d in "$root"/*; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  case "$name" in quarantine|reclaiming) continue;; esac
  echo "provisioned directory PRESENT: $name"
  ls -A "$d" | sed 's/^/    holds: /'
  found=1
done
[ "$found" = 0 ] && echo "no provisioned directory under the workspaces root"
exit 0

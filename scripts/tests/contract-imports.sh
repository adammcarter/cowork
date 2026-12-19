#!/usr/bin/env bash
# The Contract stays a vocabulary. CoworkContract is the one place every box
# meets, so it is also the first place a convenience would land and stay: a
# helper that reads a file, a cache that needs a class, an import of whatever
# was nearest. Two rules keep it to values, checked here because the manifest
# can only speak for cowork's own modules, not for the system ones:
#
#   imports   every file imports Foundation or CoworkFailures and nothing
#             else, however the import is spelled (@testable, @preconcurrency,
#             an access level, or `import struct Module.Type`).
#
#   values    no actor and no class: a Contract type is a struct, an enum or a
#             protocol, so it means the same in every process that holds it.
#
# Exits non-zero and names every offence.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

contract="Sources/CoworkContract"
allowed='^(Foundation|CoworkFailures)$'
bad=0

[[ -d "$contract" ]] || { echo "no $contract folder"; exit 1; }

while IFS= read -r -d '' file; do
  while IFS= read -r line; do
    module="$(sed -E \
      -e 's/^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*//' \
      -e 's/^(public|package|internal|private|fileprivate)[[:space:]]+//' \
      -e 's/^import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let|actor)[[:space:]]+)?//' \
      -e 's/[^A-Za-z0-9_].*$//' <<<"$line")"
    if [[ ! "$module" =~ $allowed ]]; then
      echo "imports: $file imports $module"
      bad=1
    fi
  done < <(grep -E '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*((public|package|internal|private|fileprivate)[[:space:]]+)?import[[:space:]]' "$file")

  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    echo "values: $file:$hit"
    bad=1
  done < <(grep -nE '^[[:space:]]*((@[A-Za-z_]+|public|package|internal|private|fileprivate|open|final|nonisolated|distributed)[[:space:]]+)*(actor|class)[[:space:]]+[A-Za-z_]' "$file")
done < <(find "$contract" -name '*.swift' -print0)

exit $bad

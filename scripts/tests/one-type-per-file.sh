#!/usr/bin/env bash
# One type per file. Counts top-level type declarations (struct, class, actor,
# enum, protocol at column 0, any access level) in every Swift file under
# Sources and Tests. Extensions and nested types are not counted: a suite's
# helpers live in its private extension, and a nested type is indented.
# Exits non-zero and names every file with more than one.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
bad=0
while IFS= read -r file; do
  n=$(grep -cE '^(public |package |internal |private |fileprivate )?(final |indirect )?(struct|class|actor|enum|protocol) [A-Z]' "$file" || true)
  if [[ "$n" -gt 1 ]]; then
    echo "$file: $n top-level types"
    bad=1
  fi
done < <(find Sources Tests -name '*.swift' -not -path '*/.build/*')
exit $bad

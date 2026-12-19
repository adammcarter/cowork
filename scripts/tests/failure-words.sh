#!/usr/bin/env bash
# Failure words. Two rules about the source that no behaviour test can hold,
# kept here beside shape and neutral rather than in a test that reads files.
#
#   edge       CoworkTools, CoworkToolKit and CoworkMCP are where words reach a
#              client. None of them turns an error into text: no
#              String(describing:), String(reflecting:), .localizedDescription,
#              and no error, failure, fault or refusal dropped bare into a string.
#
#   lowercase  every word a failure says (a FailureWord literal) is lowercase:
#              letters, digits, dots, underscores and hyphens, never a capital,
#              so one vocabulary reads the same on every surface.
#
#   prefixed   a word can also reach a surface as the head of a message, as in
#              ToolFailure(message: "workspace.unsupported: …") or an error's
#              description. A string literal that opens with one token and a
#              colon is such a word, and is held to the same rule: no camelCase.
#              (A sentence-case lead such as "Required: " is prose, not a word.)
#
#   typed      a tool's own refusal says its word as a type: ToolFailure takes a
#              ToolRefusal case or prose, and ToolResult a FailureWord, a
#              SaidFailure or prose, so the compiler holds which words exist and
#              the walk test holds how each is spelt. What is left to read here
#              is the prose: no free-text failure constructor, and no prose in an
#              edge module that opens with a dotted word, which is a word written
#              as text where a type was meant.
#
#   catalogue  every type in Sources that adopts FailureNaming has its samples
#              in Tests/TestSupport/Failures/FailureCatalogue.swift, so the walk
#              test reaches each of its cases.
#
# Exits non-zero and names every offence.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

bad=0

edge="$(grep -rnE --include='*.swift' \
  'String\(describing:|String\(reflecting:|\.localizedDescription|\\\((error|failure|fault|refusal)\)' \
  Sources/CoworkTools Sources/CoworkToolKit Sources/CoworkMCP || true)"
if [[ -n "$edge" ]]; then
  echo "an edge module turns an error into text:"
  echo "$edge"
  bad=1
fi

capitals="$(grep -rnoE --include='*.swift' \
  '\.(refused|fault)\("[^"]*[A-Z][^"]*"\)' Sources || true)"
if [[ -n "$capitals" ]]; then
  echo "a failure word has a capital letter:"
  echo "$capitals"
  bad=1
fi

prefixed="$(grep -rnoE --include='*.swift' \
  '"[a-z][A-Za-z0-9_.-]*[A-Z][A-Za-z0-9_.-]*: ' Sources || true)"
if [[ -n "$prefixed" ]]; then
  echo "a message opens with a camelCase word:"
  echo "$prefixed"
  bad=1
fi

untyped="$(grep -rnE --include='*.swift' \
  'ToolFailure\((kind|message):|ToolResult\((failure: "|message:)' Sources || true)"
worded="$(grep -rnoE --include='*.swift' \
  '"[a-z][a-z0-9_-]*\.[a-z0-9_.-]*[a-z0-9]: ' \
  Sources/CoworkTools Sources/CoworkToolKit Sources/CoworkMCP || true)"
worded+="$(grep -rnE --include='*.swift' \
  '(prose|refusal):[[:space:]]*"[a-z][a-z0-9_-]*\.[a-z0-9_.-]*[a-z0-9]"' \
  Sources/CoworkTools Sources/CoworkToolKit Sources/CoworkMCP || true)"
if [[ -n "$untyped" ]]; then
  echo "a tool refusal is built from free text, not a typed word:"
  echo "$untyped"
  bad=1
fi
if [[ -n "$worded" ]]; then
  echo "an edge module writes a word as text where a type was meant:"
  echo "$worded"
  bad=1
fi

adopters="$(grep -rhoE --include='*.swift' \
  '(struct|enum|class|actor|extension)[[:space:]]+[A-Z][A-Za-z0-9_.]*[[:space:]]*:[^{]*\bFailureNaming\b' Sources \
  | sed -E 's/^(struct|enum|class|actor|extension)[[:space:]]+([A-Za-z0-9_.]+).*/\2/' | sort -u)"
catalogue="Tests/TestSupport/Failures/FailureCatalogue.swift"
[[ -n "$adopters" ]] || { echo "no type in Sources adopts FailureNaming"; bad=1; }
for type in $adopters; do
  if ! grep -qE "^[[:space:]]*${type##*.}Samples\.catalogued," "$catalogue"; then
    echo "${type} adopts FailureNaming and is not in $catalogue"
    bad=1
  fi
done

exit $bad

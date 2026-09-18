#!/usr/bin/env bash
# A tagged commit's tag and the version its binary reports are the same version.
#
# CoworkVersion.current is a hand-edited constant because an installed binary
# lives far from any checkout and still has to answer `--version`; there is no
# `git describe` available to it at runtime. So the constant is the build-time
# copy of the tag, and nothing but this check keeps the copy honest.
#
# The invariant is about RELEASES, not about every commit. Between releases the
# constant is expected to run ahead of the newest tag — that is what preparing a
# release looks like, and a check that called it an error would refuse to go
# green until you tagged, while tagging waits on green. So: if this commit
# carries a version tag, that tag and the constant must agree. Otherwise there
# is nothing yet to disagree with.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

source_file="Sources/CoworkTools/CoworkVersion.swift"

constant="$(rg -o 'current = "([^"]+)"' -r '$1' "$source_file" 2>/dev/null)"
if [[ -z "$constant" ]]; then
  echo "version: no version constant found in $source_file" >&2
  exit 1
fi

# Every version tag pointing at HEAD. A commit may carry more than one.
mapfile -t tags < <(git tag --points-at HEAD --list 'v*' 2>/dev/null)

if [[ ${#tags[@]} -eq 0 ]]; then
  newest="$(git tag --list 'v*' --sort=-v:refname | head -1)"
  echo "version: $constant, untagged commit (newest release tag ${newest:-none})"
  exit 0
fi

for tag in "${tags[@]}"; do
  if [[ "$tag" == "v$constant" ]]; then
    echo "version: $constant matches $tag"
    exit 0
  fi
done

echo "version: this commit is tagged ${tags[*]}, but $source_file says $constant" >&2
echo "         a release binary must report the version it was tagged as" >&2
exit 1

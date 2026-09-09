#!/usr/bin/env bash
# Build and install the rewrite as cowork-next, leaving the legacy cowork alone.
# COWORK_PREFIX overrides ~/.cowork for isolated installation proofs.
# Carry required runtimes, re-sign the incoming copy, and execute --version.
# The real MCP journey is tested separately against temporary config and records.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix="${COWORK_PREFIX:-$HOME/.cowork}"
bin="$prefix/bin"

say() { printf '  %s\n' "$*"; }
die() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

say "building release"
\swift build -c release --package-path "$root" --product cowork >/dev/null
built="$(\swift build -c release --package-path "$root" --show-bin-path)/cowork"
[ -x "$built" ] || die "no binary at $built"
needed="$(otool -L "$built" | awk '/@rpath\/.*\.dylib/ {print $1}' | sed 's|@rpath/||')"
mkdir -p "$bin"
tmp="$bin/.cowork-next.incoming"
trap 'rm -f "$tmp"' EXIT
cp "$built" "$tmp"
toolchain_lib="$(dirname "$(command -v swift)")/../lib"
for dylib in $needed; do
  found=""
  for dir in "$(dirname "$built")" "$toolchain_lib"/swift-*/macosx /usr/lib/swift; do
    [ -f "$dir/$dylib" ] && { found="$dir/$dylib"; break; }
  done
  [ -n "$found" ] || die "missing runtime $dylib"
  cp "$found" "$bin/$dylib"
  say "carried $dylib"
done
codesign --force --sign - "$tmp" >/dev/null 2>&1 || die "could not sign the copy"
mv -f "$tmp" "$bin/cowork-next"
version="$("$bin/cowork-next" --version)"
[ -n "$version" ] || die "installed binary did not report its version"
printf '\nInstalled %s — cowork %s\n' "$bin/cowork-next" "$version"

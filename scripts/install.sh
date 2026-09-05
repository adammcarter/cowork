#!/usr/bin/env bash
# Put this cowork where the machine can run it, and prove that it does.
#
# Carried over from the tree this package replaces, where the hand-rolled install
# went wrong twice, silently, in ways that looked like cowork being broken:
#
#   1 · COPYING VOIDS THE SIGNATURE. `swift build` links the binary with an
#       ad-hoc signature covering its own bytes at its own path. `cp` produces
#       a file whose signature no longer matches, and macOS answers with
#       SIGKILL — exit 137, no message, no log line.
#
#   2 · IT DOES NOT CARRY ITS OWN RUNTIME. The binary needs Swift dylibs the
#       linker reaches through `@rpath`, and outside the build tree the only
#       rpath that survives is `@loader_path`, its own directory. The dylibs
#       have to sit BESIDE the binary.
#
# Both are handled here rather than remembered, and the install ends by running
# the thing it installed. An install that cannot answer `initialize` has not
# succeeded, whatever the copy did.
#
#   COWORK_PREFIX   where to install (default ~/.cowork); the binary goes in bin/
#   COWORK_CONFIG   the configuration the proof run reads (default $prefix/config.toml)
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix="${COWORK_PREFIX:-$HOME/.cowork}"
bin="$prefix/bin"

say() { printf '  %s\n' "$*"; }
die() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

# ── Is there anything to install? ────────────────────────────────────────────
# This package is filled one feature at a time, and until the executable and its
# `stdio` verb exist there is nothing here that can replace the installed cowork.
# Refusing by name beats installing a binary that answers nothing.
if ! swift package --package-path "$root" describe --type json 2>/dev/null \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if any(p.get("type",{}).get("executable") is not None for p in d.get("products",[])) else 1)'; then
  die "this package declares no executable product yet — there is nothing to install. The installed cowork is untouched."
fi

# ── Build ────────────────────────────────────────────────────────────────────
say "building release"
swift build -c release --package-path "$root" --product cowork >/dev/null
built="$root/.build/release/cowork"
[ -x "$built" ] || die "no binary at $built"

# ── The runtime it cannot start without ──────────────────────────────────────
# Asked of the binary rather than assumed: a future toolchain may need another
# dylib, or none, and a hard-coded name would keep installing the wrong thing.
needed="$(otool -L "$built" | awk '/@rpath\/.*\.dylib/ {print $1}' | sed 's|@rpath/||')"

mkdir -p "$bin"

# ── Install ──────────────────────────────────────────────────────────────────
# The running server holds its binary open, so the file is replaced rather than
# written through: a fresh inode leaves any live process on the old one.
say "installing to $bin"
tmp="$bin/.cowork.incoming"
cp "$built" "$tmp"

toolchain_lib="$(dirname "$(xcrun --find swift 2>/dev/null || echo /usr/bin/swift)")/../lib"
for dylib in $needed; do
  found=""
  for dir in "$toolchain_lib"/swift-*/macosx /usr/lib/swift; do
    [ -f "$dir/$dylib" ] && { found="$dir/$dylib"; break; }
  done
  [ -n "$found" ] || die "the binary needs $dylib and this machine has no copy to give it"
  cp "$found" "$bin/$dylib"
  say "carried $dylib"
done

# ── Re-sign, because the copy invalidated what the linker signed ─────────────
say "re-signing"
codesign --force --sign - "$tmp" >/dev/null 2>&1 || die "could not sign the copy"
mv -f "$tmp" "$bin/cowork"

# ── Prove it runs, which is the only claim worth making ──────────────────────
# ONE request, `initialize`, over `stdio` and never a bare invocation: a bare
# cowork is the shim and would start the machine's daemon as a side effect. The
# pipe is held open for a moment because a server reaching EOF on stdin shuts
# down before answering, and silence is indistinguishable from a killed binary.
say "running it"
records="$(mktemp -d)"
trap 'rm -rf "$records"' EXIT

config="${COWORK_CONFIG:-$prefix/config.toml}"
[ -f "$config" ] || die "no configuration at $config — cowork with none serves nothing, so this script cannot tell a good install from a bad one."

hello='{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"install","version":"1"}}}'
answer="$( { printf '%s\n' "$hello"; sleep 2; } \
  | COWORK_CONFIG="$config" COWORK_RECORDS="$records" "$bin/cowork" stdio 2>/dev/null || true)"

case "$answer" in
  *'"serverInfo"'*) ;;
  "") die "the installed binary answered nothing. It was killed before it could — the signature or the runtime beside it is wrong." ;;
  *)  die "the installed binary answered something that is not an MCP hello: ${answer:0:200}" ;;
esac

version="$(printf '%s' "$answer" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | tail -1)"

# Release identity is single-sourced: a tag and the binary's own version must
# agree when both exist. A warning-free pass on an untagged tree is the normal
# development case; it refuses only on disagreement.
tagged="$(git -C "$root" describe --tags --abbrev=0 2>/dev/null || true)"
if [ -n "$tagged" ] && [ -n "$version" ] && [ "${tagged#v}" != "$version" ]; then
  die "release identity disagrees with itself: the tag says ${tagged} and the binary answers ${version}."
fi

printf '\n✓ %s — answered as cowork %s\n' "$bin/cowork" "${version:-?}"

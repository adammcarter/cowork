#!/usr/bin/env bash
# Put this cowork where the machine can run it, and prove that it does.
#
# The hand-rolled install this replaces went wrong twice, silently, in ways that
# looked like cowork being broken rather than the install being wrong:
#
#   1 · COPYING VOIDS THE SIGNATURE. `swift build` links the binary with an
#       ad-hoc signature covering its own bytes at its own path. `cp` produces
#       a file whose signature no longer matches, and macOS answers with
#       SIGKILL — exit 137, no message, no log line. It reads exactly like a
#       server that started and died on its own.
#
#   2 · IT DOES NOT CARRY ITS OWN RUNTIME. The binary needs
#       `@rpath/libswiftCompatibilitySpan.dylib`, and the rpaths baked into it
#       point at the Xcode toolchain and at `@loader_path` — its own directory.
#       Outside the build tree only `@loader_path` is reachable, so the dylib
#       has to sit BESIDE the binary. A previous install put it in `lib/`,
#       which is on no rpath at all and therefore did nothing.
#
# Both are checked here rather than remembered, and the install ends by running
# the thing it installed. An install that cannot answer `tools/list` has not
# succeeded, whatever the copy did.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix="${COWORK_PREFIX:-$HOME/.cowork}"
bin="$prefix/bin"

say() { printf '  %s\n' "$*"; }
die() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

# ── Build ────────────────────────────────────────────────────────────────────
say "building release"
swift build -c release --package-path "$root" >/dev/null
built="$root/.build/release/cowork"
[ -x "$built" ] || die "no binary at $built"

# ── The runtime it cannot start without ──────────────────────────────────────
# Asked of the binary rather than assumed: a future toolchain may need another
# one, or none, and a hard-coded name would keep installing the wrong thing.
needed="$(otool -L "$built" | awk '/@rpath\/.*\.dylib/ {print $1}' | sed 's|@rpath/||')"

mkdir -p "$bin"

# ── Install ──────────────────────────────────────────────────────────────────
# The running server holds its binary open, so the file is replaced rather than
# written through: a fresh inode leaves any live process on the old one and
# avoids "Text file busy".
say "installing to $bin"
tmp="$bin/.cowork.incoming"
cp "$built" "$tmp"

for dylib in $needed; do
    found=""
    for dir in "$(dirname "$(xcrun --find swift 2>/dev/null || echo /usr/bin/swift)")/../lib/swift-6.2/macosx" \
               /usr/lib/swift; do
        [ -f "$dir/$dylib" ] && { found="$dir/$dylib"; break; }
    done
    [ -n "$found" ] || die "the binary needs $dylib and this machine has no copy to give it"
    # BESIDE the binary, because @loader_path is the only rpath that survives
    # leaving the build tree.
    cp "$found" "$bin/$dylib"
    say "carried $dylib"
done

# ── Re-sign, because the copy invalidated what the linker signed ─────────────
say "re-signing"
codesign --force --sign - "$tmp" >/dev/null 2>&1 || die "could not sign the copy"
mv -f "$tmp" "$bin/cowork"

# ── Prove it runs, which is the only claim worth making ──────────────────────
#
# ONE request, and `initialize` is the right one. Both failures this script
# exists to prevent — a voided signature and a missing runtime — stop the
# process before it can answer anything at all, so an answer here rules out both
# and is the whole reason to run it.
#
# It deliberately does not go on to ask for the tool list. A server whose stdin
# has already reached EOF is on its way out and answers nothing further; getting
# a list needs a client that holds the pipe open, which is a test harness rather
# than an install step. Claiming a tool count from a run that could not have
# produced one is the kind of thing this file is here to stop.
say "running it"
records="$(mktemp -d)"
trap 'rm -rf "$records"' EXIT

# A configuration, because cowork with none serves nothing and says nothing —
# which an install script cannot tell from a binary that was killed. Measured
# while writing this: the probe reported a broken install twice for a binary
# that was perfectly fine and simply had nothing to serve.
config="${COWORK_CONFIG:-$prefix/config.toml}"
[ -f "$config" ] || die "no configuration at $config — cowork with none serves nothing, so this script cannot tell a good install from a bad one. Write one and run this again."

# THE PIPE IS HELD OPEN, and it took three false alarms to learn why. A release
# build reaching EOF on stdin shuts down cleanly — correctly, it is what a
# client hanging up means — and it does so before it has answered. Feeding the
# request from a file therefore produces silence, which is indistinguishable
# from the binary having been killed. A real client holds the pipe; so does this.
hello='{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"install","version":"1"}}}'
# `stdio` AND NOT A BARE INVOCATION. A bare cowork is the shim: it would find
# or START the daemon that serves this machine, and an install script must not
# leave a daemon running as a side effect of proving a binary answers. `stdio`
# is one session on these pipes, which is exactly the claim being made here.
answer="$( { printf '%s\n' "$hello"; sleep 2; } \
    | COWORK_CONFIG="$config" COWORK_RECORDS="$records" "$bin/cowork" stdio 2>/dev/null || true)"

case "$answer" in
    *'"serverInfo"'*) ;;
    "") die "the installed binary answered nothing. It was killed before it could — the signature or the runtime beside it is wrong, and cowork is not what is broken." ;;
    *)  die "the installed binary answered something that is not an MCP hello: ${answer:0:200}" ;;
esac

version="$(printf '%s' "$answer" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | tail -1)"

# ADR 024 clause 5: "Release identity is single-sourced. The tag, embedded
# binary version, published checksum, and release manifest must agree before
# publication."
#
# Checked HERE rather than in a test, because the disagreement is between the
# binary and the REPOSITORY, and no unit test can see a tag. On 2026-08-15 the
# tag said v0.1.0 and the binary said 0.0.1 - so an install reported a release
# that had never been cut, and nothing anywhere could notice.
#
# A warning and not a refusal: installing from an untagged working tree is the
# normal case during development, and a hard stop would make the check
# something people route around. It refuses only when both exist and DISAGREE.
tagged="$(git -C "$(dirname "$0")/.." describe --tags --abbrev=0 2>/dev/null || true)"
if [ -n "$tagged" ] && [ -n "$version" ] && [ "${tagged#v}" != "$version" ]; then
    die "release identity disagrees with itself: the tag says ${tagged} and the binary answers ${version}. ADR 024 clause 5 requires they agree before publication - fix coworkReleaseVersion in Sources/Cowork/main.swift, or cut the tag this build actually is."
fi

printf '\n✓ %s — answered as cowork %s\n' "$bin/cowork" "${version:-?}"

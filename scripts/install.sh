#!/usr/bin/env bash
# Install cowork.
#
#   install.sh                 download the latest release and install it
#   install.sh <version>       download that release, e.g. 0.3.0 or v0.3.0
#   install.sh --from <file>   install a .tar.gz already downloaded
#   install.sh --source        build this checkout and install that
#
# Downloading is the default because using cowork should not require a Swift
# toolchain. --source is for working ON cowork, and is what CI stages to build
# the artifact the other paths consume, so one packaging is tested not two.
#
# However the binary arrives it is installed the same way: signed, its version
# executed before it is trusted, and any predecessor kept beside it as
# cowork-v1 rather than overwritten — a running process keeps its inode, and
# the person keeps a way back.
#
# COWORK_PREFIX overrides ~/.cowork, for isolated installation proofs.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
prefix="${COWORK_PREFIX:-$HOME/.cowork}"
bin="$prefix/bin"
repository="${COWORK_REPOSITORY:-adammcarter/cowork}"

say() { printf '  %s\n' "$*"; }
die() { printf '\n✗ %s\n' "$*" >&2; exit 1; }

mode="release"
archive=""
wanted=""
while [ $# -gt 0 ]; do
  case "$1" in
    --source) mode="source"; shift ;;
    --from) mode="archive"; archive="${2:-}"; [ -n "$archive" ] || die "--from needs a file"; shift 2 ;;
    -h|--help) sed -n '2,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option $1" ;;
    *) wanted="$1"; shift ;;
  esac
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ── Get a binary into $work/cowork, however this run was asked to ────────────

carry_runtimes() {
  # A Swift binary may link runtime dylibs by @rpath. macOS ships them in
  # /usr/lib/swift for the versions it supports, so this is usually empty; when
  # it is not, they must sit beside the binary or it will not launch.
  local binary="$1" needed toolchain_lib found
  needed="$(otool -L "$binary" | awk '/@rpath\/.*\.dylib/ {print $1}' | sed 's|@rpath/||')"
  [ -n "$needed" ] || return 0
  toolchain_lib="$(dirname "$(command -v swift)")/../lib"
  for dylib in $needed; do
    found=""
    for dir in "$(dirname "$2")" "$toolchain_lib"/swift-*/macosx /usr/lib/swift; do
      [ -f "$dir/$dylib" ] && { found="$dir/$dylib"; break; }
    done
    [ -n "$found" ] || die "missing runtime $dylib"
    cp "$found" "$bin/$dylib"
    say "carried $dylib"
  done
}

unpack() {
  # The archive holds bin/, so that extracting it straight into a prefix is
  # also a valid installation. Take whatever is under it.
  local file="$1"
  [ -f "$file" ] || die "no archive at $file"
  tar -xzf "$file" -C "$work" || die "could not read $file — is it the .tar.gz?"
  [ -x "$work/bin/cowork" ] || die "$file does not contain bin/cowork"
  mv "$work/bin/cowork" "$work/cowork"
  # Anything else under bin/ belongs beside the binary.
  mkdir -p "$bin"
  for extra in "$work"/bin/*; do
    [ -e "$extra" ] || continue
    cp "$extra" "$bin/$(basename "$extra")"
    say "carried $(basename "$extra")"
  done
  # A release archive carries the skills; one built before they existed does
  # not, and installs fine without them.
  if [ -d "$work/skills" ]; then
    mkdir -p "$prefix/skills"
    cp -R "$work/skills/." "$prefix/skills/"
  fi
}

download() {
  local version="${1:-}" tag url
  command -v curl >/dev/null || die "curl is needed to download a release"
  if [ -n "$version" ]; then
    tag="v${version#v}"
    url="https://github.com/$repository/releases/download/$tag/cowork-${tag#v}-macos-arm64.tar.gz"
  else
    say "finding the latest release"
    # `|| true` so that a failed lookup reaches the message below. Without it
    # `set -e` aborts at this assignment and the person gets curl's exit code
    # and nothing else.
    tag="$(curl -fsSL "https://api.github.com/repos/$repository/releases/latest" 2>/dev/null \
      | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1 || true)"
    [ -n "$tag" ] || die "no published release found for $repository.
  The repository may be private, or may not have cut a release yet.
  Install from a checkout instead:  $0 --source"
    url="https://github.com/$repository/releases/download/$tag/cowork-${tag#v}-macos-arm64.tar.gz"
  fi
  say "downloading $tag"
  curl -fsSL -o "$work/cowork.tar.gz" "$url" \
    || die "could not download $url — check the release exists for this platform"
  # Verify when the release publishes a checksum; a release without one still
  # installs, but say so rather than implying it was checked.
  if curl -fsSL -o "$work/cowork.tar.gz.sha256" "$url.sha256" 2>/dev/null; then
    ( cd "$work" && awk '{print $1"  cowork.tar.gz"}' cowork.tar.gz.sha256 | shasum -a 256 -c - >/dev/null ) \
      || die "checksum did not match — do not run this file"
    say "checksum verified"
  else
    say "no published checksum for $tag; skipped verification"
  fi
  unpack "$work/cowork.tar.gz"
}

build_from_source() {
  command -v swift >/dev/null || die "--source needs a Swift toolchain; omit it to download instead"
  say "building release"
  \swift build -c release --package-path "$root" --product cowork >/dev/null
  local built
  built="$(\swift build -c release --package-path "$root" --show-bin-path)/cowork"
  [ -x "$built" ] || die "no binary at $built"
  mkdir -p "$bin"
  cp "$built" "$work/cowork"
  carry_runtimes "$work/cowork" "$built"
}

case "$mode" in
  source) build_from_source ;;
  archive) mkdir -p "$bin"; unpack "$archive" ;;
  release) mkdir -p "$bin"; download "$wanted" ;;
esac

# ── Install it, identically whichever path produced it ───────────────────────

tmp="$bin/.cowork.incoming"
trap 'rm -rf "$work"; rm -f "$tmp"' EXIT
mv "$work/cowork" "$tmp"

# A downloaded file carries quarantine, and macOS refuses to execute it with a
# dialog rather than an error. Strip it before asking for --version, or the
# check below fails for a reason that has nothing to do with the binary.
xattr -dr com.apple.quarantine "$bin" 2>/dev/null || true

codesign --force --sign - "$tmp" >/dev/null 2>&1 || die "could not sign the copy"

version="$("$tmp" --version)" || die "the binary would not run"
[ -n "$version" ] || die "the binary did not report its version"

if [ -x "$bin/cowork" ] && [ ! -e "$bin/cowork-v1" ]; then
  previous="$("$bin/cowork" --version 2>/dev/null || true)"
  if [ "$previous" != "$version" ]; then
    mv "$bin/cowork" "$bin/cowork-v1"
    say "kept the predecessor as $bin/cowork-v1 (${previous:-unversioned})"
  fi
fi

mv -f "$tmp" "$bin/cowork"
[ "$("$bin/cowork" --version)" = "$version" ] || die "installed binary did not report its version"

# The skills go beside the binary so an agent on any host has one path to point
# at. They are plain markdown with frontmatter, not tied to any one agent, and
# each host adopts them its own way — copy, symlink, or read them in place.
if [ -n "${root:-}" ] && [ -n "${prefix:-}" ] && [ -d "$root/skills" ]; then
  mkdir -p "$prefix/skills"
  cp -R "$root/skills/." "$prefix/skills/"
  say "skills at $prefix/skills"
fi

printf '\nInstalled %s — cowork %s\n' "$bin/cowork" "$version"

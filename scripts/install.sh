#!/usr/bin/env bash
# Install cowork.
#
#   install.sh                 download the latest release and install it
#   install.sh <version>       download that release, e.g. 0.3.0 or v0.3.0
#   install.sh --from <file>   install a .tar.gz already downloaded
#   install.sh --source        build this checkout and install that
#   install.sh --no-skills     install the binary but link no skills into any agent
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
skills="yes"
skills_source=""
while [ $# -gt 0 ]; do
  case "$1" in
    --source) mode="source"; shift ;;
    --from) mode="archive"; archive="${2:-}"; [ -n "$archive" ] || die "--from needs a file"; shift 2 ;;
    --no-skills) skills="no"; shift ;;
    -h|--help) sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
  [ -d "$work/skills" ] && skills_source="$work/skills"
  return 0
}

# Signed in to GitHub, `gh` can fetch a release from a private repository, where
# an anonymous request is answered with a 404 that looks exactly like "no such
# release". So it is preferred when it is there and working, and plain curl is
# what everyone else gets.
have_gh() {
  command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1
}

download_with_gh() {
  local version="$1" tag file candidate
  if [ -n "$version" ]; then
    tag="v${version#v}"
  else
    say "finding the latest release"
    tag="$(gh release view --repo "$repository" --json tagName --jq .tagName 2>/dev/null || true)"
    [ -n "$tag" ] || die "no published release found for $repository."
  fi
  say "downloading $tag through gh"
  gh release download "$tag" --repo "$repository" --dir "$work" \
    --pattern "cowork-*-macos-arm64.tar.gz*" >/dev/null 2>&1 \
    || die "could not download $tag for $repository — check the release exists for this platform"
  file=""
  for candidate in "$work"/cowork-*-macos-arm64.tar.gz; do
    [ -f "$candidate" ] && { file="$candidate"; break; }
  done
  [ -n "$file" ] || die "release $tag has no macOS arm64 archive"
  if [ -f "$file.sha256" ]; then
    ( cd "$work" && shasum -a 256 -c "$(basename "$file").sha256" >/dev/null ) \
      || die "checksum did not match — do not run this file"
    say "checksum verified"
  else
    say "no published checksum for $tag; skipped verification"
  fi
  unpack "$file"
}

download() {
  local version="${1:-}" tag url
  if have_gh; then
    download_with_gh "$version"
    return 0
  fi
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
  If the repository is private, an anonymous lookup finds nothing: sign in with
  \`gh auth login\` and run this again. Otherwise it may not have cut a release yet.
  To build this checkout instead:  $0 --source"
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
  # The skills that ship with a build are the ones in the checkout it was built
  # from. They come from HERE only: a downloaded release brings its own, and
  # taking the checkout's as well would install whichever of the two was newer
  # by accident.
  [ -d "$root/skills" ] && skills_source="$root/skills"
  return 0
}

case "$mode" in
  source) build_from_source ;;
  archive) mkdir -p "$bin"; unpack "$archive" ;;
  release) mkdir -p "$bin"; download "$wanted" ;;
esac

#: @use-case:binary.install.skills_reach_every_agent_host#code
# ── Skills, and telling whoever is already connected ─────────────────────────
#
# A skill is only read if it sits somewhere an agent looks. Copying them beside
# the binary and stopping there put them where NO agent looks: the binary was
# installed, the guidance that says how to use it was not, and nothing said so.
#
# So each skill is linked, not copied, into the skills folder of every agent
# host that is here — a link, so a later install updates all of them at once.
# What is not ours is never touched: a real directory of the same name, or a
# link that points somewhere else, is left as it is and named.

# The folders agents read skills from. Grok and Codex share ~/.agents/skills. A
# host counts as present if its own directory is; a machine with one agent gets
# links for that agent and nothing is created for the others.
host_skill_dirs() {
  if [ -n "${COWORK_SKILL_DIRS:-}" ]; then
    printf '%s\n' "$COWORK_SKILL_DIRS" | tr ':' '\n'
    return 0
  fi
  [ -d "$HOME/.claude" ] && printf '%s\n' "$HOME/.claude/skills"
  [ -d "$HOME/.config/opencode" ] && printf '%s\n' "$HOME/.config/opencode/skills"
  if [ -d "$HOME/.agents" ] || [ -d "$HOME/.codex" ] || [ -d "$HOME/.grok" ]; then
    printf '%s\n' "$HOME/.agents/skills"
  fi
  [ -d "$HOME/.copilot" ] && printf '%s\n' "$HOME/.copilot/skills"
  return 0
}

# Whether a link's target is one of this installer's skills, from this prefix or
# from an earlier install under the default one.
is_ours() {
  case "$1" in "$prefix"/skills/*|*/.cowork/skills/*) return 0 ;; esac
  return 1
}

install_skills() {
  if [ "$skills" != "yes" ]; then
    say "skills not linked (--no-skills)"
    return 0
  fi
  if [ -z "$skills_source" ] || [ ! -d "$skills_source" ]; then
    say "this build carries no skills"
    return 0
  fi

  # Replaced as a whole, so a skill removed from a release is removed here too
  # rather than lingering as something no release ships.
  rm -rf "$prefix/skills.incoming"
  mkdir -p "$prefix/skills.incoming"
  cp -R "$skills_source/." "$prefix/skills.incoming/"
  rm -rf "$prefix/skills"
  mv "$prefix/skills.incoming" "$prefix/skills"
  say "skills at $prefix/skills"

  local dir link skill name
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    mkdir -p "$dir" 2>/dev/null || { say "cannot write $dir; skipped"; continue; }
    # Links of ours whose skill no longer ships now point at nothing.
    for link in "$dir"/cowork-*; do
      [ -L "$link" ] || continue
      is_ours "$(readlink "$link")" || continue
      [ -e "$link" ] || rm -f "$link"
    done
    for skill in "$prefix"/skills/*/; do
      name="$(basename "$skill")"
      link="$dir/$name"
      if [ -L "$link" ]; then
        if is_ours "$(readlink "$link")"; then
          ln -sfn "$prefix/skills/$name" "$link"
        else
          say "left $link alone: it is a link to somewhere else"
        fi
      elif [ -e "$link" ]; then
        say "left $link alone: something of yours is already there"
      else
        ln -s "$prefix/skills/$name" "$link"
      fi
    done
    say "skills linked into $dir"
  done < <(host_skill_dirs)
  return 0
}

# The ids of cowork processes started from this prefix.
#
# Kept out of a `$( ... )` on purpose. Stock macOS ships bash 3.2, which cannot
# parse a parenthesised pattern inside a command substitution — the first
# version of this was a syntax error for every user without a newer bash on
# their PATH, and it passed on the machine it was written on because that
# machine had one.
running_pids() {
  local real spelling verb
  real="$(cd "$bin" 2>/dev/null && pwd -P || true)"
  # A process records the path it was started by, and one directory has several
  # spellings: /var and /private/var are the same place on macOS, as is anything
  # reached through a symlink. Looking for only the spelling this run happens to
  # hold missed a process that was there — so every spelling, counted once.
  {
    printf '%s\n' "$bin"
    if [ -n "$real" ]; then printf '%s\n' "$real"; fi
    if [ "${real#/private/}" != "$real" ]; then printf '%s\n' "${real#/private}"; fi
  } | sort -u | while IFS= read -r spelling; do
    for verb in stdio serve; do
      # `|| true`: pgrep exits 1 when nothing matches, which is the GOOD answer
      # here, and under `set -e` with `pipefail` that would end the installer —
      # after a successful install, with a failing status and no message.
      pgrep -f "$spelling/cowork $verb" 2>/dev/null || true
    done
  done | sort -u
  return 0
}

# Replacing a binary changes nothing in a process that already started it. A
# client that connected before this install is still the previous build, and a
# daemon started after is the new one; cowork refuses that pairing on purpose,
# and the client is left getting errors with nothing to say why. So say it here,
# where it is known, rather than after somebody has spent a morning finding out.
warn_stale_clients() {
  local count
  count="$(running_pids | wc -l | tr -d ' ')"
  if [ "${count:-0}" -gt 0 ]; then
    printf '\n  %s cowork process(es) started before this install are still the previous build.\n' "$count"
    printf '  Restart the agent or MCP client behind each one, or it will keep failing\n'
    printf '  against the new daemon. Skills are read at session start, so an agent that\n'
    printf '  is already open will not see them until it is restarted either.\n'
  else
    printf '\n  Start a new agent session to pick up the skills.\n'
  fi
  return 0
}
#: @use-case:end binary.install.skills_reach_every_agent_host#code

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

install_skills

printf '\nInstalled %s — cowork %s\n' "$bin/cowork" "$version"
warn_stale_clients

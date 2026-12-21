#!/usr/bin/env bash
# Nothing personal. This repo is meant to read as a neutral project: no author's
# name outside the licence, no home paths, no machine addresses, and no test
# that only passes on the machine it was written on.
#
# It exists because a config test once read ~/.cowork/.env on the real machine
# and asserted a particular API key was in it. It passed for one person and
# failed for everybody else, and nothing in the gate had an opinion about that.
#
# Three checks:
#
#   identity   a literal that names a person, a house, or a private network.
#              Scanned over every tracked file — sources, tests, fixtures,
#              templates, docs, workflows. Placeholders are the point of the
#              list below: /Users/someone is fine, a real one is not.
#
#   templates  the same, stricter, for the files a reader copies into their own
#              config: no home path at all, invented or otherwise.
#
#   reach      a test that reaches for the real home directory. Grepping for
#              the key name would not have caught the .env test — the key name
#              was incidental, reading $HOME was the defect. So this bans the
#              act, per file, and the live suite opts out by name.
#
# Exits non-zero and names every file at fault.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

# Every check below searches with rg and reads its silence as "nothing found",
# so without rg each one passes having read nothing: on the runner it logged
# "rg: command not found" hundreds of times and the gate said ok. A check that
# cannot look has not looked.
if ! command -v rg >/dev/null 2>&1; then
  echo "nothing-personal: rg (ripgrep) is not installed, so nothing was checked"
  exit 1
fi

bad=0
self="scripts/tests/nothing-personal.sh"

# ── identity ──────────────────────────────────────────────────────────────
#
# Real values only. `/Users/` on its own is not here: the tree is full of
# `/Users/someone`, `/Users/me`, `/Users/x` and `/Users/you`, which are exactly
# what a fixture should say, and banning the prefix would mean maintaining a
# list of approved fake people.
#
# The script skips itself: a list of things no file may contain is a file that
# contains them.
identity=(
  '[a-zA-Z0-9._%+-]+@(icloud|gmail|me|outlook|hotmail|yahoo)\.com'
  '\b192\.168\.[0-9]{1,3}\.[0-9]{1,3}\b'
  '\b10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\b'
  '\b172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}\b'
  # In a URL, not bare: a backend legitimately named `local` gives
  # `[provider.local]` and `cli.local.model_args`, which are TOML paths and
  # nobody's house. A machine on the LAN shows up as somewhere to connect to.
  'https?://[A-Za-z0-9-]+\.(local|lan|home|internal)\b'
)

# The person running this, read at run time and never written down. A list of
# names no file may contain, kept in a file, is a file that names them, which
# is the very thing this script exists to keep out. So it asks the machine
# instead — the login, the commit
# address, the machine's name and the real home path — and refuses any of them
# in a tracked file. Each is matched as a fixed string, not a pattern: an
# address has a + in it and a home path has slashes.
#
# On CI the login and the machine name are the runner's ("runner", a random
# host), so they name an image rather than a person, and "runner" is an
# ordinary English word the workflows use. They are left out there; the home
# path and the commit address are still checked. An empty value — no address
# configured, say — is skipped rather than matching everything.
machine_names=()
if [[ -z "${CI:-}" ]]; then
  machine_names+=("$(id -un 2>/dev/null)" "$(hostname -s 2>/dev/null)")
fi
machine_paths=("$(git config user.email 2>/dev/null)" "$HOME")

# Collected and deduplicated rather than printed as they are found: an address
# in a file that also names its owner matches twice, and reporting one line
# twice reads as two problems.
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  echo "personal: $hit"
  bad=1
done < <(
  {
    for pattern in "${identity[@]}"; do
      git ls-files -z | grep -zv "^$self\$" | xargs -0 rg -n --no-heading "$pattern" 2>/dev/null
    done
    # A login is a word: "mark" must not fire inside "markdown". Case is ignored,
    # because a name is still a name capitalised. Anything under four characters
    # is skipped: a home of "/" would match every path in the tree.
    # On CI the list is empty, and bash 3.2 calls an empty array unbound under
    # set -u: that ended this block here and skipped the paths below.
    for name in ${machine_names[@]+"${machine_names[@]}"}; do
      (( ${#name} < 4 )) && continue
      git ls-files -z | grep -zv "^$self\$" | xargs -0 rg -n --no-heading -i -w -F -e "$name" 2>/dev/null
    done
    for value in "${machine_paths[@]}"; do
      (( ${#value} < 4 )) && continue
      git ls-files -z | grep -zv "^$self\$" | xargs -0 rg -n --no-heading -i -F -e "$value" 2>/dev/null
    done
  } | sort -u
)

# ── templates ─────────────────────────────────────────────────────────────
#
# Stricter than the identity check, and deliberately so. A template is copied
# into somebody's own config, so a home path in one is wrong even when it names
# a made-up person: the reader is meant to write their own, and templates say
# `~/` precisely so there is nothing to substitute. `/Users/someone` in a test
# fixture is a placeholder; in a template it is an instruction to nowhere.
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  echo "template: $hit"
  bad=1
done < <(
  git ls-files -z 'templates/*' \
    | xargs -0 rg -n --no-heading '/Users/|\b(192\.168|10\.0|172\.16)\.' 2>/dev/null
)

# ── authorship ────────────────────────────────────────────────────────────
#
# The checks above read files. This one reads who wrote them, because an
# address in a commit is the one thing here that cannot be edited out later:
# rewriting history changes every hash after it, and by then the address is
# already on a fork and in anyone's clone.
#
# A personal address reaches a commit by accident — a fresh machine, a clone
# made before ~/.gitconfig was set, a CI job with its own identity — and
# nothing in an ordinary review shows it.
#
# Only whatever history is present is checked: CI clones one commit by
# default, which still covers the commit being pushed.
while IFS= read -r author; do
  [[ -z "$author" ]] && continue
  echo "authorship: $author is not a no-reply address"
  bad=1
done < <(
  git log --format='%ae%n%ce' 2>/dev/null \
    | sort -u \
    | rg -v '@users\.noreply\.github\.com$|^$' \
    | rg -v '^noreply@'
)

# ── reach ─────────────────────────────────────────────────────────────────
#
# A file that both builds a path from the home directory AND reads a file is
# a test whose result depends on whose machine it runs on. Checked per file
# rather than per line because the .env test spanned two of them, and so does
# every natural way of writing it.
#
# Comparing against NSHomeDirectory() is not reaching — that is how you prove
# the product expands a tilde, and the answer is the same everywhere. It is
# the read that makes it personal.
#
# LiveBackendStage is the deliberate exception and stays one: it drives real
# agent CLIs against the machine's own credentials, carries the `.live` trait
# so it is off unless COWORK_LIVE=1, and returns nil rather than failing when
# the machine has nothing to dispatch.
allowed_to_reach='Tests/TestSupport/Stages/LiveBackendStage.swift'

while IFS= read -r file; do
  [[ "$file" == "$allowed_to_reach" ]] && continue
  # A tilde or an absolute home path written as a literal counts as reaching
  # just as much as calling for the home directory does: LiveBackendStage says
  # "~/.cowork/config.toml" on one line and expands it on the next, and
  # `URL(filePath: "/Users/someone/.cowork/.env")` never calls anything at all.
  rg -q 'NSHomeDirectory|expandingTildeInPath|homeDirectoryForCurrentUser|"~/|"/Users/' "$file" || continue
  rg -q 'contentsOf|contentsOfFile|contentsOfDirectory' "$file" || continue
  echo "reaches home: $file reads a file under the real home directory"
  bad=1
done < <(find Tests -name '*.swift' -not -path '*/.build/*')

exit $bad

#!/usr/bin/env bash
# bootstrap: what a fresh clone or worktree needs before the first commit.
# Idempotent; run it whenever, it changes nothing that is already right.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Commit hooks live in the repo, not in .git, so they are versioned and shared
# by every worktree. core.hooksPath is repository-level configuration, so one
# run covers every worktree of this repository.
git -C "$root" config core.hooksPath .githooks
chmod +x "$root"/.githooks/*

# mise.toml pins the formatter and linter. It is the one place their versions
# are written down, so read the wanted version out of it rather than repeating
# it here, and say plainly when what is installed is not what the tree was
# formatted against — a different version disagrees about code nobody touched.
# sed, not rg: bootstrap is the first thing a fresh clone runs, before the
# contributor has installed anything at all.
wanted() {
    sed -n "s/^$1 = \"\([^\"]*\)\".*/\1/p" "$root/mise.toml" 2>/dev/null | head -1
}

if command -v mise >/dev/null 2>&1; then
    mise install --quiet 2>/dev/null || true
fi

for tool in swiftformat swiftlint; do
    want="$(wanted "$tool")"
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "  missing  $tool ${want:+$want }— mise install, or brew install $tool" >&2
        continue
    fi
    have="$("$tool" --version 2>/dev/null | head -1 | tr -d '[:space:]')"
    if [[ -n "$want" && "$have" != "$want" ]]; then
        echo "  differs  $tool $have, but this tree is formatted against $want" >&2
    else
        echo "  ok       $tool $have"
    fi
done
echo "  hooks    $(git -C "$root" config core.hooksPath)"

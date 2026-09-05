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

for tool in swiftformat swiftlint; do
    if command -v "$tool" >/dev/null 2>&1; then
        echo "  ok       $tool $("$tool" --version 2>/dev/null | head -1)"
    else
        echo "  missing  $tool — brew install $tool" >&2
    fi
done
echo "  hooks    $(git -C "$root" config core.hooksPath)"

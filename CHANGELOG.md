# Changelog

## 0.3.0 — 2026-09-15

First public release.

### Added

- **MIT licence.**
- **README** with setup instructions written to be followed by a coding agent:
  build, install, write the configuration, register the MCP server, confirm it.
- **`examples/`** — one commented configuration template per CLI: `claude`,
  `codex`, `cursor`, `grok`, `opencode`. Every template is loaded by the real
  loader in the test suite, so one that would be refused cannot ship.
- **CONTRIBUTING.md**, separating how to run the project from the architecture,
  which stays in AGENTS.md.
- **`ReplacementGuard`** — a configuration file holding U+FFFD is refused by
  name before the parser sees it. Such a file was not valid UTF-8 when it was
  written, and handing it on reached a decoder assertion in the TOML library.

### Changed

- **Dependencies are pinned exactly** — `swift-argument-parser` 1.8.2 and
  `swift-toml` 2.0.0 — so a release builds the same bytes a year from now.
- **One version constant.** `cowork --version` and the MCP `serverInfo` both
  read `CoworkVersion.current`, and can no longer disagree.
- **Every module has folders.** `CoworkBackends`, `CoworkCLI`, `CoworkToolKit`
  and `CoworkFiles` were flat lists of up to 46 files; the test tree now mirrors
  the source tree, and `TestSupport` is grouped by what each piece is.
- **Every target in `Package.swift` says what it owns**, ordered bottom-up so
  the manifest reads as the dependency graph it describes.
- **Tests no longer depend on the working directory.** Paths resolve through
  `PackageRoot`, which finds `Package.swift` rather than counting levels, so the
  suite runs the same under `swift test`, an IDE, and CI.
- **Timing assertions state what they exclude** rather than what one idle
  machine once measured.
- `surface2-journey.py` is now `binary-identity-journey.py`, named for what it
  proves: that the command string cowork hands a client points at the binary it
  was launched from.

### Removed

- Internal working notes, verification results and an empty ADR placeholder.
- Configuration fixtures that were snapshots of a real installation.

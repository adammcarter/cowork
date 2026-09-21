# Changelog

## Unreleased

### Changed

- **The installer puts the skills where agents read them.** It used to copy
  them beside the binary, into a folder no agent reads, and stop: the binary
  was installed and the guidance that says how to use it was not, with nothing
  to say so. Each skill is now linked into the skills folder of every agent
  host that is present (Claude Code, Codex, Grok, OpenCode, Copilot). A link,
  so a later install updates all of them at once. A real directory, or a link
  to somewhere else, under a skill's name is left as it is and named.
  `--no-skills` installs the binary alone.
- **The installer works while the repository is private.** Signed in to
  GitHub it fetches the release through `gh`; anonymously a private repository
  answers with a 404 that reads as "no such release". Finding nothing now says
  to run `gh auth login`.
- **The installer says when something already running is the old build.**
  Replacing a binary changes nothing in a process that already started it, and
  the new daemon refuses a client from the previous build. It counts them and
  says to restart.

### Fixed

- An install whose closing step found no running cowork process exited with a
  failing status, silently, after installing successfully.
- The skills a release carries were overwritten by whichever copy was in the
  checkout the installer happened to be run from.
- A skill dropped by a release lingered in `~/.cowork/skills` and in every
  host's folder.

## 0.4.0 — 2026-09-21

### Changed

- **`examples/` is gone; use `templates/`.** Two shipped sets of configuration
  files disagreed with each other — the template teaches
  `env:YOUR_CURSOR_API_KEY` and a `/path/to/…` that cannot be left as it is,
  while the example said `env:CURSOR_API_KEY` and a home path that was only
  right on one machine. `cp examples/claude.toml ~/.cowork/config.toml` no
  longer works: copy `templates/config.toml.template` and fill in every
  `CHANGE ME`.
- **The skills say plainly that nobody is told when a worker ends.** Waiting
  and monitoring were bullets among bullets; a dispatch nobody waits on
  finishes silently and is never read, and because workers are detached by
  default that outlives the session that started it.

### Added

- **The gate refuses anything personal in the tree** — a name, an address, a
  private network, a home path in a template, a commit written under a
  non-noreply address, or a test that reads a file under the real home. That
  last one exists because a config test once read `~/.cowork/.env` and
  asserted a particular key was in it: it passed for one person and failed for
  everybody else.
- **CI on every push**, not only at tag time, on a runner whose Swift is not
  the newest. The package previously compiled on one laptop and nowhere else.
- **`CoworkFilesTests`** — the target every other target sits on had no tests
  of its own. Eleven behaviours now state what a lock file must be before it
  is held, what a directory is created as, that a published file appears whole
  or not at all, that a commitment compares without disclosing, and that a
  refusal names the rule and never the contents.

### Fixed

- Four defects the runner found that a laptop could not, including two tests
  that could not have failed whatever the code did.
- A scripted worker in the test doubles lingered on the wall clock rather than
  an injected one, so any test reaching a timeout waited it out for real.

## 0.3.0 — 2026-09-15

First public release.

### Added

- **MIT licence.**
- **README** with setup instructions written to be followed by a coding agent:
  build, install, write the configuration, register the MCP server, confirm it.
- **`templates/`** — a starter `config.toml` that works once its `CHANGE ME`
  values are filled, plus one commented fragment per CLI (`claude`, `codex`,
  `cursor`, `grok`, `opencode`), per provider, and per MCP server. Every one is
  loaded by the real loader in the test suite, so one that would be refused
  cannot ship, and each opens by saying what it is, when to reach for it and
  where it goes.
- **CONTRIBUTING.md**, separating how to run the project from the architecture,
  which stays in AGENTS.md.
- **`ReplacementGuard`** — a configuration file holding U+FFFD is refused by
  name before the parser sees it. Such a file was not valid UTF-8 when it was
  written, and the TOML library has been seen to trap on one. Which assertion
  fired was never established; the refusal does not depend on knowing.

### Changed

- **A dispatch's transcript is written as the worker writes it**, under every
  output rule rather than only `raw`. A row naming an extractor used to hold
  every byte back until an answer existed, so a monitor watching a long run saw
  nothing at all until it ended, and a run that never produced a parseable
  answer left almost nothing behind. The rule still decides what the ANSWER is;
  it no longer decides whether the work can be watched.
- **The extracted answer is kept on the record**, beside the state it justifies,
  and served by `dispatch_status` as `answer-display` under the same budget the
  task is held to — 4096 bytes reading one record, 256 in a page, truncation
  stated. It used to be written over the transcript, which is where it lived
  before; a caller wanting every byte reads the transcript.
- **`served` no longer depends on how a worker was attached.** The transcript is
  what is kept on every path, so every record says `transcript`. `extractor`
  names a rule that RAN, so it is absent on an explicitly detached worker whose
  kernel streams no parser ever read.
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

### Known limitations

- **A credential a worker echoes in escaped form survives in the transcript.**
  Redaction is a literal byte comparison, and `\u0061` is not the bytes of `a`.
  A kernel-written transcript has always had this; now that every path keeps a
  transcript, every path carries it. The extracted answer is decoded before it
  is redacted, so the field a caller reads is not affected. Pinned by a test so
  it is a known property rather than a surprise.
- **Records written before this version are labelled `served: transcript`**
  though their `stdout.log` holds the extracted answer, because that is where
  the answer was kept then. Records carry no version stamp, so old and new
  cannot be told apart; a heuristic would mislabel new records that legitimately
  extracted nothing.
- **Transcripts are much larger than they were** on rows naming an extractor,
  since the whole stream is kept rather than one answer. Sealed output is swept
  at fourteen days by default; `[retention]` bounds it by size, and is worth
  setting on a machine dispatching often.

### Removed

- Internal working notes, verification results and an empty ADR placeholder.
- Configuration fixtures that were snapshots of a real installation.

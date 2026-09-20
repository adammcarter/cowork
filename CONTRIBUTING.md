# Contributing

The architecture, the module boundaries and the conventions the code is held to
are in [AGENTS.md](AGENTS.md). Read that first — this file is only how to run
things.

## Setting up a clone

```bash
./scripts/bootstrap.sh
```

Once per clone or worktree. It points git at the versioned hooks in
`.githooks/`, so pre-commit formats staged Swift with **swiftformat** and
refuses the commit on any **swiftlint** finding.

Both are pinned in `mise.toml`, because the gate runs `swiftlint --strict` and
a different version of either tool disagrees about code nobody touched:

```bash
mise install                          # exactly the pinned versions
brew install swiftformat swiftlint    # or your own, at your own risk
```

`bootstrap.sh` says `differs` rather than `ok` when what you have is not what
the tree was formatted against, so a confusing red gate has an obvious cause.

Style is not reviewed by a person. The tools own it, and their configuration
(`.swiftformat`, `.swiftlint.yml`) is the argument, not a reviewer's taste.

## The gate

```bash
./scripts/tests/gate.sh
```

One command, and the only thing that means green. Every check runs even after an
earlier one fails, so a single run tells you everything that is wrong:

| Check | What it is |
|---|---|
| `build` | `swift build --build-tests` |
| `format` | `swiftformat --lint .` |
| `lint` | `swiftlint lint --strict` |
| `shape` | one top-level type per file |
| `version` | a tagged commit reports the version it was tagged as |
| `tests` | `swift test` |
| `use-cases` | the behaviour matrix, if `uc` is installed — skipped otherwise |

`COWORK_STRESS=1 ./scripts/tests/gate.sh` adds the soak suites. They carry the `.soak`
trait and are otherwise skipped, which is what keeps the normal gate at well
under a minute.

Run the gate from the package root. Some suites spawn the real binary and the
Python journey drivers in `scripts/`, and they find those through
`PackageRoot`, which locates `Package.swift` rather than trusting the working
directory — so `swift test` from anywhere works, and so does an IDE runner.

## Tests

Test-first, and exhaustively: the simple case, then refusals by name, then the
edges (empty, huge, hostile, unicode, boundaries), then load.

Conventions that matter when reading the suite:

- one test file per behaviour, and nothing else in it;
- tests at the top of the file, helpers in a `private extension` at the bottom,
  so a reader sees what is proven before how the proof was arranged;
- test doubles are small types adopting the same protocol, kept in
  `Tests/TestSupport` and shared — fakes, not mocks;
- a load or soak case carries the `.soak` trait.

Some behaviours cannot be proven in-process — that a detached worker outlives
the process that started it, or that the command string cowork hands a client
points at the right binary. Those are driven by Python scripts in `scripts/`
that launch the real binary in a throwaway directory. They are tests, not
tooling.

### The use-case matrix

`use-cases/` holds the behavioural specification: one YAML row per behaviour,
each bound to the suite that proves it. It is the specification, written before
the test and the code.

This needs the `uc` tool, which is not public. **Without it the gate skips both
use-case checks and everything else still runs**, so you can contribute without
it. If you do have it: a row is wrong-sized if it cannot go red for one rule,
each test file is wrapped in the row's `//: @use-case:` marker pair, and
`use-cases/verifiers/suites.tsv` is the row-to-suite registry.

## Commits

One commit per logical step, with a message that says why rather than what — the
diff already says what. The manifest and the module layout are load-bearing
documentation here, so a change to either is worth a sentence explaining the
shape it is moving toward.

## Version

The version lives in one place, `Sources/CoworkTools/CoworkVersion.swift`, read
by both `cowork --version` and the MCP `serverInfo`. The git tag is the source
of truth; that constant is the build-time copy, because an installed binary sits
far from any checkout and still has to answer `--version`.

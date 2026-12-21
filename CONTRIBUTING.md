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
| `build` | `swift build --build-tests`, with the explicit import check: an import the manifest does not declare is a build error |
| `format` | `swiftformat --lint .` |
| `lint` | `swiftlint lint --strict` |
| `shape` | one top-level type per file |
| `neutral` | nothing personal in the tree: no names, home paths or private addresses |
| `boundaries` | every import read against the manifest, whatever the build recompiled |
| `contract` | CoworkContract imports only Foundation and CoworkFailures, and holds no actor or class |
| `words` | a failure reaches a client only as a lowercase failure word, never as an error turned into text |
| `version` | a tagged commit reports the version it was tagged as |
| `tests` | `swift test` with the soak off, writing the event stream Use Cases reads |
| `soak` | only under `COWORK_STRESS=1`: the soak tests on their own, folded into the same stream |
| `use-cases verify` | turns that run into a verdict per use case |
| `journeys` | the Python journeys against the real binary and real processes |
| `use-cases gate` | `use-cases status --gate`: does any use case block? |

`COWORK_STRESS=1 ./scripts/tests/gate.sh` adds the soak suites. They carry the `.soak`
trait and are otherwise skipped, which keeps their cost out of the normal gate. When
asked for, they run as a step of their own after the ordinary suites, never beside them:
their load starved time-limited tests on a three-core runner.

Run the gate from the package root. Some suites spawn the real binary and the
Python journey drivers in `scripts/tests/`, and they find those through
`PackageRoot`, which locates `Package.swift` rather than trusting the working
directory — so `swift test` from anywhere works, and so does an IDE runner.

## Live runs

A few suites dispatch real agent CLIs against this machine's own configuration
and credentials, so they spend real tokens. They carry the `.live` trait and run
only under `COWORK_LIVE=1`, on the one backend `COWORK_LIVE_BACKEND` names as
`<row>/<model>`, at the effort `COWORK_LIVE_EFFORT` gives when the row takes one:

```bash
COWORK_LIVE=1 COWORK_LIVE_BACKEND=codex/<model> COWORK_LIVE_EFFORT=low \
  swift test --filter Live
```

With `COWORK_LIVE_BACKEND` unset nothing is dispatched. The end-to-end journeys
that drive a real Claude Code session against a real install are run by hand
with `python3 scripts/tests/e2e/run.py`; its docstring lists the options.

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
points at the right binary. Those are driven by Python scripts in `scripts/tests/`
that launch the real binary in a throwaway directory. They are tests, not
tooling.

### Use cases

`use-cases/` holds the behavioural specification, written before the test and
the code: one file per feature, `use-cases/<group>/<feature>.yml`, and
`use-cases.yml` at the root says how the tree is read. A use case is proven by
a test at the matching path, `Tests/<Target>/<group>/<feature>/<Slug>Tests.swift`,
and each test sits inside a marker pair that names its use case and route:
`// @use-case:<id>#unit-tests.<name>` before the `@Test` line and
`// @use-case:end <id>#unit-tests.<name>` after the test.

`use-cases-bridge.yml` says how the tests run: `swift test` writing Swift
Testing's event stream, which Use Cases reads into one verdict per use case.
`use-cases verify --run` does that by itself; the gate does it around its own
test run, so the suites run once. `use-cases status --gate` then says whether
anything blocks. Verdicts live in `.use-cases/`, belong to the checkout that
ran them, and are never committed.

This needs the `use-cases` tool. **Without it the gate skips the use-case
checks and everything else still runs**, so you can contribute without it.
`use-cases validate` checks the files and markers without running a test.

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

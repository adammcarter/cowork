# cowork

Cowork dispatches work to other agents and watches it. It knows FORMATS, never
products: every concrete program, model, key and server is plugged in through
`~/.cowork/config.toml`.

## Protocol-oriented

This package is written protocol-first. A module's public face is a set of
protocols that say what a thing DOES; concrete types are private, or internal
at most, and a caller never names one.

What that means in practice, to be expanded as the code grows:

- **Design the protocol before the type.** The first file in a module states
  the contract; the second satisfies it. A test is written against the
  protocol and passes a fake through it.
- **Small protocols, composed.** One capability per protocol — something that
  reads records, something that spawns a process, something that renders an
  invocation. A type adopts several; nothing adopts one that does everything.
- **Behaviour in extensions, requirements kept minimal.** A protocol requires
  the few things an adopter must supply, and protocol extensions give every
  adopter the rest for free. Default implementations are the norm, override
  the exception.
- **Value types by default.** Structs and enums adopt the protocols; a class
  appears only where identity or shared mutable state is the point, and then
  it is an actor.
- **Boundaries are protocols.** Between modules, the dependency is on a
  protocol the lower module publishes, never on its types. The manifest
  enforces the direction; the protocol keeps it swappable and testable.
- **Fakes, not mocks.** A test double is a small type adopting the same
  protocol, kept in `TestSupport`, shared by every suite that needs it.
- **Tests at the top, helpers at the bottom.** A test file opens with its tests;
  the fixtures, builders and picking functions they lean on sit in a `private
  extension` of the suite at the end of the file. A reader sees what is proven
  before how the proof was arranged.
- **One type per file, named for the type.** A file holds one protocol, struct,
  enum, class or actor and its extensions, and is called what the type is
  called. A nested type that grows past a few lines moves to its own file. A
  file with two types in it is a file whose name is already lying.

## Shape

Every module is a direct target under Sources, with its tests under Tests.
Cowork is the executable entry point; CoworkCLI owns the verbs and composes
CoworkTools with the daemon and engine capabilities those verbs need.

CoworkTransport owns byte channels, framing, sockets, readiness and process
identity. It depends only on CoworkFiles. CoworkDaemon owns configuration
reloads, attachment, admission, dispatch service and shutdown. Its Protocol
folder keeps SessionAsk and RegistryResult as single enums; Launch, Registry,
Backends and Output group wire-owned payloads, validation and diagnostics.
Conversation payloads remain with their existing engine owners.

CoworkMCP owns the generic Session machinery: JSON-RPC ids, batches,
cancellation, progress, the MCP handshake, resource routing and logging
delivery. Small protocols supply the host capabilities; MCP imports neither
CoworkDaemon nor CoworkRecords. CoworkToolKit owns JSON, ToolHandling,
ToolResult and ToolFailure, schemas, argument validation, excerpts and cursors.
Its typed filters and cursors use CoworkRecords and CoworkRegistry, with no
daemon dependency.

CoworkTools composes those lower surfaces. Client talks to the daemon;
ParentTools act on a worker the caller started; ChildTools act for the worker;
UtilityTools describe the installation; RoleTools render role invocations.
Registry composes the read, write, child and role sets and supplies MCP's
daemon attachment, transcript resources, diagnostics and result rendering.
Each tool keeps its schema, handler and answer together. There is no Shared
folder.

CoworkFiles owns shared file operations. CoworkConfig loads typed configuration;
V1Loader and its section extensions sit together under Loading/Versions.
CoworkRecords owns durable records and output. CoworkWorkers runs one dispatch;
CoworkRegistry holds many and is fed by Workers' settlement path. CoworkBackends
probes and describes configured backend capabilities. Dependencies point from
composition toward these engine modules, and from them toward configuration
and file operations, never back toward MCP or tools.

Test targets follow module ownership. CoworkRegistryWireTests keeps the heavy
registry acceptance suites in a separate process. TestSupport supplies shared
fakes and fixtures, with MCPProbe and RegistryProbe as executable fixtures.
The use-cases matrix remains the behavioural specification; its verifier
registry resolves suite types independently of their target directories.

## Use cases first

The matrix is the specification, and it comes before any test or code.

1. **Write the rows first**, at the grain of one behaviour each, and show them
   to the owner before a test exists. A row is wrong-sized if it cannot go red
   for one rule. Each row carries four scenarios where they apply: `golden`
   (the path that works), `bad` (every refusal, by name), `edge` (empty, huge,
   hostile, unicode, boundaries), `stress` (load, concurrency, soak). Think
   these through up front; the tests are written from them.
2. **Red tests from the rows.** One test file per row, and nothing else in it:
   - the file is wrapped in the row's marker pair, `//: @use-case:<row id>` on
     line one and `//: @use-case:end <row id>` last, written by `uc bind`;
   - the suite is `@Suite("<row id>")` on a struct named cleanly from the
     row's slug: `workers.stdin.argv_delivery_feeds_nothing` is
     `ArgvDeliveryFeedsNothingTests`;
   - tests at the top, helpers in a `private extension` at the bottom;
   - a load or soak case carries the `.soak` trait and runs only under
     `COWORK_STRESS=1`, so a row is one suite and the gate stays fast.
3. **Green**, then `uc verify --row <id>`. The verifier
   (`use-cases/verifiers/run.sh`) finds the file by its marker, filters
   `swift test` on the suite TYPE — Swift Testing filters on ids, never display
   names — and fails when the run matched nothing. A verifier that cannot fail
   is not a verifier.

`use-cases/verifiers/suites.tsv` is the row-to-suite registry; keep it in step.
`uc scan` runs in the gate, so a marker out of place or a row without a suite
turns the gate red.

## Trust boundary

Everything running as the user is trusted. A process with the user's uid can
read any other of their processes' environment through the kernel, connect to
the socket, state any session's lineage, and edit the record files it owns; no
user-land daemon can isolate same-uid code, and this one does not claim to.
The daemon defends the boundaries it can hold: other users on the machine,
what a worker is *handed* (environment built from nothing, one credential by
reference, only its declared tool servers), what reaches a log or a refusal,
and its own lifecycle under crash, load and time. Decided 2026-09-08 after the
security fleet; a reconnect/cancel capability token is a follow-up that raises
the bar without pretending to be a boundary, and real confinement is a feature.

## Working here

Run `scripts/bootstrap.sh` once per clone or worktree. It points git at the
versioned hooks in `.githooks/`: pre-commit formats staged Swift with
swiftformat and refuses the commit on any swiftlint finding. Style is never
reviewed by a person; the tools own it.

Test-first, exhaustively: simple to complex, edge cases, and load. The gate is
`scripts/gate.sh`; `/merge` runs it and nothing else. Landing installs through
`scripts/install.sh`.

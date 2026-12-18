# cowork

Cowork dispatches work to other agents and watches it. It knows FORMATS, never
products: every concrete program, model, key and server is plugged in through
`~/.cowork/config.toml`.

<!-- use-cases:begin v1 -->
## Use Cases

This repository works use case first. Behaviour is agreed as use cases before tests and code are written, and each change is proven by the Use Cases commands. The use cases are YAML files in each scope's use cases folder: the use_cases_dir its use-cases.yml names, use-cases/ by default. Agents follow the use-case-driven-development skill of the Use Cases plugin. The tool's own guides are listed by: use-cases docs
<!-- use-cases:end v1 -->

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

**A test folder mirrors the use case's file.** A use case in `use-cases/<group>/<feature>.yml` is proven by `Tests/<Target>/<group>/<feature>/<Slug>Tests.swift`, in lowercase folders, with the type and `@Suite("<full id>")` derived from the id. The `CoworkRegistryWireTests` target's root is `Tests/CoworkDaemonTests/Registry`, so its use cases sit under `Registry/<group>/<feature>/`. Tests that prove no use case keep their own folders.

**A test double is `Mock<Something>`; a real thing used in a test keeps its own
name.** `MockSpawner` starts no process and `MockOrderedStorage` records the
order its wrapped stores were called in — those stand in for something. An
in-memory store and a hand-turned clock do not: `MemoryRecordStore` really
stores records and `ManualClock` really conforms to `Clock`, so a test using
one is using the real object, which is the first choice rather than a
concession. Naming them `Mock` would hide that.
Cowork is the executable entry point; CoworkCLI owns the verbs and composes
CoworkTools with the daemon and engine capabilities those verbs need.

CoworkTransport owns byte channels, framing, sockets, readiness and process
identity. It depends only on CoworkFailures and CoworkFiles. CoworkDaemon owns configuration
reloads, attachment, admission, dispatch service and shutdown. Its Protocol
folder keeps SessionAsk and RegistryResult as single enums; Launch, Registry,
Backends and Output group wire-owned payloads, validation and diagnostics.
Conversation payloads remain with their existing engine owners.

CoworkMCP owns cowork's MCP session on the official Swift SDK (module `MCP`),
protocol 2026-07-28 only. Its SDK folder keeps ChannelTransport, which holds
cowork's framing, request admission and the worker's bounded drain in front of
the SDK over CoworkTransport's byte channels, and SDKSession, which serves
tools, tasks, cancellation, progress and transcript resources and writes
diagnostics to stderr and the task's status line. Small protocols in Session
supply the host capabilities; MCP imports neither CoworkDaemon nor
CoworkRecords. CoworkToolKit owns JSON, ToolHandling,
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

CoworkFailures is the floor: every module depends on it and it depends on
nothing. A failure there says a fixed word and the id it is about; its detail
goes to stderr or the daemon log, never to a client. CoworkFiles owns shared
file operations. CoworkConfig loads typed configuration;
V1Loader and its section extensions sit together under Loading/Versions.
CoworkRecords owns durable records and output. CoworkWorkers runs one dispatch;
CoworkRegistry holds many and is fed by Workers' settlement path. CoworkBackends
probes and describes configured backend capabilities. Dependencies point from
composition toward these engine modules, and from them toward configuration
and file operations, never back toward MCP or tools.

Test targets follow module ownership. CoworkRegistryWireTests keeps the heavy
registry acceptance suites in a separate process. TestSupport supplies shared
fakes and fixtures, with MCPProbe and RegistryProbe as executable fixtures.
The `use-cases/` tree is the behavioural specification. Each test is tied to its use case by a `// @use-case:<id>#unit-tests.<name>` marker pair around it, and `use-cases-bridge.yml` turns `swift test` results into verdicts.

## Trust boundary

Everything running as the user is trusted. A process with the user's uid can
read any other of their processes' environment through the kernel, connect to
the socket, state any session's lineage, and edit the record files it owns; no
user-land daemon can isolate same-uid code, and this one does not claim to.
The daemon defends the boundaries it can hold: other users on the machine,
what a worker is *handed* (environment built from nothing, one credential by
reference, only its declared tool servers), what reaches a log or a refusal,
and its own lifecycle under crash, load and time. A reconnect and cancel
capability token would raise the bar without pretending to be a boundary; real
confinement is a feature, not a claim this version makes.

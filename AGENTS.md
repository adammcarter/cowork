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

Eight boxes, fifteen targets. Every module is a direct target under Sources,
with its tests under Tests. Arrows point down only:

```text
                 ENTRY                      the only box that names real types
                /     \
        FRONT DOOR     DAEMON ──▶ ENGINE ──▶ worker programs
     (MCP, swift-sdk)     │        │    │
             │            │     RECORDS CONFIG
             ▼            ▼        ▼    ▼
            CONTRACT  ◀───┴────────┴────┘       values only, no I/O
      PLATFORM under every box but Contract; failure words under all
```

| Box | Targets | Its one job | May import |
|---|---|---|---|
| Entry | Cowork, CoworkCLI | Turn a command line into one wired process | every box |
| Front door | CoworkMCP, CoworkToolKit, CoworkTools | Show cowork as MCP tools, tasks and resources | Contract, Platform; swift-sdk and swift-log in CoworkMCP only |
| Contract | CoworkContract | The one vocabulary: ids, request, record, ask, answer | failure words |
| Daemon | CoworkDaemon | The one resident: lifecycle, admission, reload, both socket ends | Engine, Records, Config, Contract, Platform |
| Engine | CoworkWorkers, CoworkRegistry, CoworkBackends | Run one dispatch, hold many, probe backends | Records, Config, Contract, Platform |
| Records | CoworkRecords | Keep what must outlive every process | Contract, Platform |
| Config | CoworkConfig | Turn config.toml into typed rows | Contract, Platform, swift-toml |
| Platform | CoworkFiles, CoworkTransport | Wrap the operating system | failure words |
| (leaf) | CoworkFailures | What a failure may say | nothing |

The manifest declares these arrows and nothing more. The gate builds with
`--explicit-target-dependency-import-check error` and also reads every file's
imports (`scripts/tests/boundaries.sh`), so an import the manifest does not
declare is refused, in a test target as much as a source one. A test target
declares every module its files import.

**Entry.** Cowork is the executable and parses arguments, nothing else.
CoworkCLI owns the verbs and composes the boxes beneath it: it is the only
target that names concrete types from more than one box, and it hands the
front door the daemon's client.

**Front door.** CoworkMCP owns cowork's MCP session on the official Swift SDK
(module `MCP`), protocol 2026-07-28 only, and is the only production target
that imports the SDK (CoworkMCPTests also imports it to drive the session). Small protocols supply its host capabilities. CoworkToolKit owns
JSON, ToolHandling, ToolResult and ToolFailure, schemas, argument validation,
excerpts and cursors. CoworkTools holds cowork's own tools: ParentTools act on
a worker the caller started, ChildTools act for the worker, UtilityTools
describe the installation, and Registry composes them and supplies MCP's
transcript resources, diagnostics and result rendering. Skills holds the
catalogue of cowork's own skills, built into the binary through links to
`skills/`, which a caller's session serves and a worker's does not. Each tool keeps its
schema, handler and answer together; there is no Shared folder. The front door
never imports the daemon: it is handed a `DaemonCalling` from the Contract.

**Contract.** CoworkContract is the one vocabulary every box speaks: dispatch
ids, the request, the record, the asks and answers that cross the socket, and
the `DaemonCalling` and `LinkEnding` seam. It holds values only: structs,
enums and protocols, importing Foundation and CoworkFailures and nothing else
(`scripts/tests/contract-imports.sh`). A type that crosses the socket or that
the front door names lives here; anything that does I/O does not.

**Daemon.** CoworkDaemon is the one resident per user: its lifecycle, session
attachment and admission, configuration reloads, the dispatch service, and
both ends of the socket, the served wire and the client that calls it. It owns
the socket, the lock and the pid file.

**Engine.** CoworkWorkers runs one dispatch: invocation, environment,
credentials, tool servers, the worker's stream and its settlement.
CoworkRegistry holds many and is fed by Workers' settlement path.
CoworkBackends probes and describes what each configured backend can do,
reporting what it observed and never a verdict.

**Records, Config, Platform.** CoworkRecords keeps durable records, retained
output and task notes. CoworkConfig loads typed configuration; V1Loader and
its section extensions sit together under Loading/Versions. CoworkFiles owns
shared file operations; CoworkTransport owns byte channels, framing, sockets,
readiness and process identity, and depends only on CoworkFailures and
CoworkFiles.

**Failure words.** CoworkFailures is the floor: every module may depend on it
and it depends on nothing. A failure there says a fixed word and the id it is
about; its detail goes to stderr or the daemon log, never to a client.

**A test folder mirrors the use case's file.** A use case in `use-cases/<group>/<feature>.yml` is proven by `Tests/<Target>/<group>/<feature>/<Slug>Tests.swift`, in lowercase folders, with the type and `@Suite("<full id>")` derived from the id. The heavy registry acceptance suites live in CoworkDaemonTests under `Tests/CoworkDaemonTests/Registry`, so their use cases sit under `Registry/<group>/<feature>/`. Tests that prove no use case keep their own folders.

**A test double is `Mock<Something>`; a real thing used in a test keeps its own
name.** `MockSpawner` starts no process and `MockOrderedStorage` records the
order its wrapped stores were called in — those stand in for something. An
in-memory store and a hand-turned clock do not: `MemoryRecordStore` really
stores records and `ManualClock` really conforms to `Clock`, so a test using
one is using the real object, which is the first choice rather than a
concession. Naming them `Mock` would hide that.

Test targets follow module ownership and appear with their first test.
CoworkBinaryTests drives the built binary end to end. TestSupport supplies shared fakes and fixtures, with
MCPProbe as an executable fixture; it gains a dependency when the first fake
that needs it lands.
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
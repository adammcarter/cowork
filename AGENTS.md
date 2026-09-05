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

One module per responsibility, dependencies pointing one way, downward:

```
Sources/
├── cowork/          the executable and its verbs
├── CoworkWire/      transport: stdio, the socket, the daemon and the shim
├── CoworkTools/     the MCP surface: ParentTools · ChildTools · UtilityTools · Shared
└── Engine/          what the tools, the monitor verb and the daemon all use
    ├── CoworkConfig/     config.toml → typed rows, a versioned schema
    ├── CoworkRecords/    what is on disk about every dispatch
    └── CoworkWorkers/    running one: render the command, spawn, watch, settle
```

`cowork → CoworkWire → CoworkTools → CoworkWorkers → CoworkConfig`, with
`CoworkRecords` read by Tools and Workers. Engine is a folder, not a module: the
three inside it are separate targets so the compiler holds the boundary, and
the folder says they sit beneath the tools rather than beside them.

Inside `CoworkTools`, one folder per tool, each holding exactly `Schema`,
`Handler` and `Answer`. Three groups: `ParentTools` act on a worker the caller
started, `ChildTools` are called by a worker about itself, `UtilityTools`
describe the installation and own nothing.

`use-cases/` mirrors `Sources/`: a row, its tests and its code share a name.
Rows are written before the code that satisfies them.

## Working here

Run `scripts/bootstrap.sh` once per clone or worktree. It points git at the
versioned hooks in `.githooks/`: pre-commit formats staged Swift with
swiftformat and refuses the commit on any swiftlint finding. Style is never
reviewed by a person; the tools own it.

Test-first, exhaustively: simple to complex, edge cases, and load. The gate is
`scripts/gate.sh`; `/merge` runs it and nothing else. Landing installs through
`scripts/install.sh`.

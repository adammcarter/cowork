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

## Shape

One module per responsibility, dependencies pointing one way, downward:

```
cowork → CoworkWire → CoworkTools → CoworkRun → CoworkDispatch → CoworkConfig
                                  ↘          ↘               ↘  CoworkRecords
```

Inside `CoworkTools`, one folder per tool, each holding exactly `Schema`,
`Handler` and `Answer`. Three groups: `ParentTools` act on a worker the caller
started, `ChildTools` are called by a worker about itself, `UtilityTools`
describe the installation and own nothing.

`use-cases/` mirrors `Sources/`: a row, its tests and its code share a name.
Rows are written before the code that satisfies them.

## Working here

Test-first, exhaustively: simple to complex, edge cases, and load. The gate is
`scripts/gate.sh`; `/merge` runs it and nothing else. Landing installs through
`scripts/install.sh`.

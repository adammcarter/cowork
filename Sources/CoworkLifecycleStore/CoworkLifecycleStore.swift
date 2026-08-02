// CoworkLifecycleStore
//
// One crash-consistency protocol with one owner.
//
// The record, the reducer, terminal-claim rules, generations, and the history that
// publishes them. This was two targets in the rejected design; splitting them let the
// compiler permit a state commit without its event — legal half-operations of one
// transaction. That is precisely the failure this rewrite exists to remove: state
// decided in one place and published in another.
//
// The exposed surface must make a half-transition unrepresentable. Raw append,
// acknowledge and mutation primitives do not leave this module.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

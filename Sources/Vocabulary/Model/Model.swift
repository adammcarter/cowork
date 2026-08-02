// CoworkModel
//
// The narrow cross-target vocabulary. Depends on nothing; several things depend on it.
//
// Narrow is the whole point. The old build grew four different Outcome types for one
// idea. A symbol enters here only when its meaning is stable across at least two
// module boundaries AND no owning module can expose something narrower. Banned
// outright: SDK types, parser ASTs, persistence encodings, cursors, descriptors,
// process handles, credential bytes, store implementations.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

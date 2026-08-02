// CoworkCLITransport
//
// Interpret a CLI descriptor, own its capability probe, and speak its protocol.
//
// Separate from the endpoint transport not merely because the protocols differ, but
// because the allowed dependencies differ: this one legitimately holds process
// authority. A single transport module could not express that asymmetry.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

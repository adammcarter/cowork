// CoworkEvidenceStore
//
// Bounded per-dispatch worker and protocol evidence.
//
// Separate from lifecycle persistence because a guardian must be able to write evidence
// while remaining unable to name lifecycle mutation. Different writers, different
// authority, different volume, different retention.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

// CoworkGuardian
//
// Run one dispatch process. Own execution; own no authority.
//
// Its transport, containment, clocks and evidence, mapping platform facts into domain
// observations and speaking only to the station. It cannot import the lifecycle store:
// a guardian that could name lifecycle mutation would make 'owns no authority' a
// convention rather than a fact.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

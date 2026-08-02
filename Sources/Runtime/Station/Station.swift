// CoworkStation
//
// The resident service and composition root: the only lifecycle authority.
//
// High fan-out is acceptable here and nowhere else — composing is the job. It also owns
// dispatch-plan assembly and authoritative query semantics, which were separate
// targets in the rejected design and had no independent authority to justify
// themselves. Watch it: absorbing work is correct, becoming a junk drawer is not.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

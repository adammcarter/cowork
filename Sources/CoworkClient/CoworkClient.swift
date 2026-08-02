// CoworkClient
//
// Reach the station, bridge stdio MCP, check compatibility, front the reader commands.
//
// Outbound. Owns no state and its death cancels nothing. Must not import CoworkStation
// — that absence is the boundary, and it is what makes the bridge genuinely stateless
// rather than merely documented as such. Also carries __declare, which is one
// capability-authenticated client operation and not a module of its own.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

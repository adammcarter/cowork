// CoworkEndpointTransport
//
// Discover endpoint models, run the dialect and tool loop, own its capability probe.
//
// Must compile without CoworkProcess. A remote model must not be one refactor away
// from spawning anything on the host — that absence is the boundary.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

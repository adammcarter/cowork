// MCPServer
//
// Adapt authenticated loopback MCP requests and context identity to the station.
//
// Inbound. Imports the station; keeps the SDK and the wire format out of the station's
// own lifecycle implementation.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

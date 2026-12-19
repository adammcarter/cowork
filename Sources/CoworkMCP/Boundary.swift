// CoworkMCP, in the Front door box.
//
// cowork's MCP session on the official Swift SDK, protocol 2026-07-28 only.
// The only target that imports the SDK; host capabilities arrive as small
// protocols.
//
// May import: CoworkFailures, CoworkTransport, CoworkContract, CoworkToolKit; MCP, Logging from outside.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

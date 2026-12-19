// CoworkTools, in the Front door box.
//
// cowork's own tools and the composition that serves them: parent tools,
// worker tools and utility tools. It reaches the daemon only through the
// Contract's DaemonCalling, which Entry hands it.
//
// May import: CoworkFailures, CoworkTransport, CoworkContract, CoworkToolKit, CoworkMCP.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

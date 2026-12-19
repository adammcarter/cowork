// CoworkDaemon, in the Daemon box.
//
// The one resident per user: lifecycle, admission, configuration reload, and
// both ends of the socket, the served wire and the client that calls it.
//
// May import: CoworkFailures, CoworkFiles, CoworkTransport, CoworkContract, CoworkConfig, CoworkRecords, CoworkWorkers, CoworkRegistry, CoworkBackends.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

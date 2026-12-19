// CoworkWorkers, in the Engine box.
//
// Runs exactly one dispatch: builds the invocation from the configured row,
// places credentials and tool servers, reads the worker's stream and settles
// its verdict.
//
// May import: CoworkFailures, CoworkFiles, CoworkTransport, CoworkContract, CoworkConfig, CoworkRecords.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

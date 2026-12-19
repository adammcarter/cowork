// CoworkRegistry, in the Engine box.
//
// Holds the many dispatches one cowork is responsible for, fed by the Workers
// settlement path: the ledger, adoption and conversations.
//
// May import: CoworkFailures, CoworkContract, CoworkRecords, CoworkWorkers.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

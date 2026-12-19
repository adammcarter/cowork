// CoworkContract, in the Contract box.
//
// The one vocabulary every box speaks: ids, the request, the record, the ask
// and the answer, and the DaemonCalling seam the front door is handed. Values
// only: it imports Foundation and CoworkFailures and nothing else, and holds
// no actor or class.
//
// May import: CoworkFailures.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

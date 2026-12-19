// CoworkBackends, in the Engine box.
//
// Probes and describes what each configured backend can do, reporting observed
// facts and never inventing a verdict.
//
// May import: CoworkFailures, CoworkContract, CoworkConfig, CoworkWorkers.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

// CoworkTransport, in the Platform box.
//
// Byte channels, framing, unix sockets, readiness and process identity: the
// plumbing every process boundary crosses.
//
// May import: CoworkFailures, CoworkFiles.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

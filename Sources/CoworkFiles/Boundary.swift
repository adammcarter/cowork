// CoworkFiles, in the Platform box.
//
// Shared file operations: atomic writes, permissions, locks, directory
// creation, published files.
//
// May import: CoworkFailures.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

// Cowork, in the Entry box.
//
// The binary itself: argument parsing and nothing else. Every verb it offers
// is defined in CoworkCLI.
//
// May import: CoworkCLI; ArgumentParser from outside.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

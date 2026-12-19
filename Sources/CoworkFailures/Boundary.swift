// CoworkFailures, in the Failures (the leaf) box.
//
// What a failure may say: its fixed word, the id it is about, and where its
// detail is written. It depends on nothing of ours, so every box may depend on
// it.
//
// May import: nothing of ours.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

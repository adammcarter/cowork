// CoworkRecords, in the Records box.
//
// Keeps what must outlive every process: dispatch records, retained output,
// task notes, and the retention ceilings that drop them.
//
// May import: CoworkFailures, CoworkFiles, CoworkContract.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

// CoworkConfig, in the Config box.
//
// Turns ~/.cowork/config.toml into typed rows: the schema every key is
// validated against, the v1 loader, credentials, and the refusals a bad file
// earns.
//
// May import: CoworkFailures, CoworkFiles, CoworkContract; TOML from outside.
// The manifest declares exactly this, and the build's explicit import check
// refuses anything else. This file holds no code: the box exists before what
// fills it, and the file goes when the target's first real file lands.

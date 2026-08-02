// CoworkVerification
//
// Black-box acceptance against the built executable, and immutable fixtures.
//
// Never linked into production. Deliberately NOT a fixture container with reach into
// every module: package-level access is package-wide, so a test-support target that
// needs internals tempts someone to widen a production API to serve it. Per-module
// white-box tests belong in real test targets using @testable.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

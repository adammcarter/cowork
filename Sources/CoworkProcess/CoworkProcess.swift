// CoworkProcess
//
// Every Darwin process, descriptor, process-group, signal, liveness and containment operation.
//
// The most strongly evidenced boundary in the package. The old build had three
// separate posix_spawn sites that drifted apart, and all three of its worst defects
// lived in that drift: a child inheriting a sibling's death pipe and orphaning its
// keeper; a death-pipe writer without FD_CLOEXEC that any foreign spawn could hold
// open forever; and no signal mask anywhere, so every worker was born unable to hear
// SIGTERM and every 'graceful' termination was really the SIGKILL.
//
// It imports no cowork target. It answers in platform facts; CoworkGuardian maps
// those into domain observations. Giving this module domain knowledge is how it
// starts deciding outcomes.
//
// This file exists so the target compiles while it is still empty. Types arrive
// when a behaviour needs them and a failing test asks for them — not before. An
// empty type here would be a guess at an interface nobody has earned yet, and on
// a package this size a guessed interface tends to survive.

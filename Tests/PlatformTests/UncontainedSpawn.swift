import Darwin
import Foundation

/// The defect, reproduced on purpose.
///
/// This is `posix_spawn` written the way all three of the previous build's spawn
/// sites were written: file actions for the descriptors it meant to pass, no
/// `POSIX_SPAWN_CLOEXEC_DEFAULT`, and no `POSIX_SPAWN_SETSIGMASK`. It exists only so
/// the calibration suite can demonstrate that the instrument detects both defects
/// when they are present.
///
/// Nothing in this file is a proposal for how `Platform` should be written. It is
/// the control: without it, "the child holds nothing extra" and "the child's mask is
/// empty" are claims no run in this suite has ever seen fail for a real reason, and
/// a green light nobody has watched go red is decoration.
func spawnUncontained(
    executable: String,
    arguments: [String],
    fileActions: [CInt: CInt]
) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    guard posix_spawn_file_actions_init(&actions) == 0 else {
        throw FixtureError.systemCallFailed("posix_spawn_file_actions_init", errno: errno)
    }
    defer { posix_spawn_file_actions_destroy(&actions) }
    for (childDescriptor, parentDescriptor) in fileActions.sorted(by: { $0.key < $1.key }) {
        posix_spawn_file_actions_adddup2(&actions, parentDescriptor, childDescriptor)
    }

    var identifier: pid_t = -1
    let argv = [executable] + arguments
    let code = withCStringArray(argv) { argumentVector in
        withCStringArray([]) { environmentVector in
            posix_spawn(&identifier, executable, &actions, nil, argumentVector, environmentVector)
        }
    }
    guard code == 0 else {
        throw FixtureError.systemCallFailed("posix_spawn (uncontained control)", errno: code)
    }
    return identifier
}

/// argv and envp want a NULL-terminated array of mutable C strings, and Swift's
/// bridging will not hand one over for free.
func withCStringArray<Result>(
    _ strings: [String],
    _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Result
) -> Result {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for pointer in pointers where pointer != nil { free(pointer) } }
    return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
}

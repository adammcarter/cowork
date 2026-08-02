import Darwin

/// A child process cowork started, and the one place it starts one.
///
/// The build being replaced had three `posix_spawn` sites, and all three of its
/// worst defects lived in the drift between them: a site without
/// `POSIX_SPAWN_CLOEXEC_DEFAULT` handed a worker descriptors 0–13 where four were
/// named and 12 was another dispatch's shutdown pipe, so releasing the first
/// dispatch never gave its keeper the EOF it was waiting for; and no site anywhere
/// set a signal mask, so with libdispatch's pool blocking SIGTERM under Swift
/// concurrency, every worker was born unable to hear the polite signal and every
/// termination cowork reported as graceful was performed by the SIGKILL that
/// followed it.
///
/// The remedy is not that spawning moved into one module. It is that the attribute
/// construction, the file actions, the descriptor calculation, the mask and the
/// call are one pipeline with one implementation. Higher-level APIs may arrive
/// later; they delegate here.
public struct ChildProcess: Sendable {
    public let processIdentifier: pid_t

    public enum Failure: Error, CustomStringConvertible {
        case systemCallFailed(String, code: CInt)

        public var description: String {
            switch self {
            case .systemCallFailed(let call, let code):
                "\(call) failed: \(String(cString: strerror(code))) (\(code))"
            }
        }
    }

    /// Starts `executable` holding exactly `descriptors`, seeing exactly
    /// `environment`, and with an empty signal mask whatever the calling thread had
    /// blocked.
    ///
    /// `arguments` are handed to the kernel as argv after the executable path. No
    /// shell is involved, so text that looks like an option or like two words is one
    /// argument and stays one.
    public static func spawn(executable: String,
                             arguments: [String],
                             environment: [String: String],
                             descriptors: InheritedDescriptors) throws -> ChildProcess {
        let declared = descriptors.declared

        // Every declared handle is first duplicated above the highest number the
        // declaration asks for, and the file actions then read only from those
        // copies. Without this, a caller asking for two numbers to trade places gets
        // the first `dup2` destroying the source of the second and the child
        // receiving one handle twice. Nothing about that request is unusual — it is
        // only awkward for an implementation that dup2s in place, and that
        // awkwardness is not the caller's to carry.
        let staging = (declared.keys.max() ?? 2) + 1
        var staged: [CInt: CInt] = [:]
        defer { for handle in staged.values { close(handle) } }
        for (number, handle) in declared {
            let copy = fcntl(handle, F_DUPFD, staging)
            guard copy >= 0 else {
                throw Failure.systemCallFailed("fcntl(F_DUPFD) for child descriptor \(number)", code: errno)
            }
            staged[number] = copy
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            throw Failure.systemCallFailed("posix_spawn_file_actions_init", code: errno)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        // The staged copies are sources, never targets, so they keep the
        // close-on-exec that CLOEXEC_DEFAULT gave them and do not survive into the
        // child. Only the numbers named on the left of a dup2 do.
        for (number, copy) in staged {
            let code = posix_spawn_file_actions_adddup2(&actions, copy, number)
            guard code == 0 else {
                throw Failure.systemCallFailed("posix_spawn_file_actions_adddup2 to \(number)", code: code)
            }
        }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            throw Failure.systemCallFailed("posix_spawnattr_init", code: errno)
        }
        defer { posix_spawnattr_destroy(&attributes) }

        // An empty mask, set explicitly, because the mask a child inherits is the
        // mask of the thread that spawned it and cowork spawns from Swift
        // concurrency's pool. A worker that cannot hear SIGTERM makes every grace
        // window elapse unheard.
        var mask = sigset_t()
        sigemptyset(&mask)
        var code = posix_spawnattr_setsigmask(&attributes, &mask)
        guard code == 0 else {
            throw Failure.systemCallFailed("posix_spawnattr_setsigmask", code: code)
        }
        code = posix_spawnattr_setflags(&attributes,
                                        Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK))
        guard code == 0 else {
            throw Failure.systemCallFailed("posix_spawnattr_setflags", code: code)
        }

        var identifier: pid_t = -1
        code = withNullTerminated([executable] + arguments) { argumentVector in
            withNullTerminated(environment.map { "\($0.key)=\($0.value)" }) { environmentVector in
                posix_spawn(&identifier, executable, &actions, &attributes,
                            argumentVector, environmentVector)
            }
        }
        // `posix_spawn` returns the error rather than setting errno.
        guard code == 0 else {
            throw Failure.systemCallFailed("posix_spawn(\(executable))", code: code)
        }
        return ChildProcess(processIdentifier: identifier)
    }
}

/// argv and envp want a NULL-terminated array of mutable C strings, and Swift's
/// bridging will not hand one over for free.
private func withNullTerminated<Result>(
    _ strings: [String],
    _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Result
) -> Result {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for pointer in pointers { free(pointer) } }
    return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
}

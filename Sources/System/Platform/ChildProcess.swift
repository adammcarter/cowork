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
        case standardStreamDeclaredTwice(CInt)

        public var description: String {
            switch self {
            case .systemCallFailed(let call, let code):
                "\(call) failed: \(String(cString: strerror(code))) (\(code))"
            case .standardStreamDeclaredTwice(let number):
                """
                descriptor \(number) is described twice: once by its stream parameter and \
                once in `additional`. Name it in one place — the stream parameter can say \
                everything the `additional` entry could.
                """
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
        // `additional` may not name 0, 1 or 2, and the declaration is refused here —
        // before a process exists — rather than resolved. Measured before this guard:
        // `declared` folds `additional` in after the streams, so `additional[2]` beat
        // `standardError: .closed` and the child was born holding a stderr its call
        // site said in as many words it did not have.
        //
        // Refusal rather than precedence, because the three stream parameters have no
        // defaults by construction. Precedence is the right tool when one statement is
        // a default and the other an override; here there is no default, so a
        // collision is two contradictory statements with no ground for preferring
        // either, and silently resolving it in either direction rebuilds the trap this
        // type exists to prevent — a declaration that reads one way at the call site
        // and behaves another. And the rule is "may not name" rather than "may not
        // contradict" because an agreeing duplicate is one edit away from a
        // disagreeing one, while the caller loses nothing by writing it once.
        for number in CInt(0)...2 where descriptors.additional[number] != nil {
            throw Failure.standardStreamDeclaredTwice(number)
        }

        let declared = descriptors.declared

        // Every declared handle is first duplicated above the highest number the
        // declaration asks for, and the file actions then read only from those
        // copies. Without this, a caller asking for two numbers to trade places gets
        // the first `dup2` destroying the source of the second and the child
        // receiving one handle twice. Nothing about that request is unusual — it is
        // only awkward for an implementation that dup2s in place, and that
        // awkwardness is not the caller's to carry.
        //
        // `F_DUPFD_CLOEXEC` rather than `F_DUPFD`, because close-on-exec is a property
        // of the descriptor and not of the open file, so a plain `F_DUPFD` copy is born
        // without the mark its original carried. No child of this spawn could tell the
        // difference — CLOEXEC_DEFAULT does not consult the flag — so the cost fell
        // entirely on everybody else in the process: measured with one thread staging
        // and another spawning ordinarily, 59 of 60 unrelated children were born
        // holding a descriptor this process had explicitly marked close-on-exec.
        let staging = (declared.keys.max() ?? 2) + 1
        var staged: [CInt: CInt] = [:]
        defer { for handle in staged.values { close(handle) } }
        for (number, handle) in declared {
            let copy = fcntl(handle, F_DUPFD_CLOEXEC, staging)
            guard copy >= 0 else {
                throw Failure.systemCallFailed("fcntl(F_DUPFD_CLOEXEC) for child descriptor \(number)", code: errno)
            }
            staged[number] = copy
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            throw Failure.systemCallFailed("posix_spawn_file_actions_init", code: errno)
        }
        defer { posix_spawn_file_actions_destroy(&actions) }
        // The staged copies are sources, never dup2 targets, and that alone is why they
        // do not survive into the child: CLOEXEC_DEFAULT closes every descriptor no file
        // action named as a target, marked or not. This comment used to credit the
        // close-on-exec flag instead, and that was measurably false — the copies carried
        // no such flag, and believing they did is what left the leak described at the
        // staging loop above unnoticed for as long as it was.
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
        // Every disposition put back to its default, because an empty mask is only
        // half of whether a child can hear anything. `exec` resets a handler to
        // SIG_DFL on its own but carries SIG_IGN through untouched, and a Swift server
        // has no way to handle SIGTERM without first ignoring it — the default action
        // would kill it before the dispatch source ever fired. So cowork's own correct
        // shutdown code is the parent every worker is born from, and it was handing
        // each of them the same deafness the mask above exists to prevent. Measured
        // from that parent: mask empty as promised, the worker's SIGTERM still
        // SIG_IGN, `kill(pid, SIGTERM)` ignored, the SIGKILL performing the
        // termination. Ledger A10 by its second door, and ledger A4's standard defence
        // — `signal(SIGPIPE, SIG_IGN)` in the parent — is a third way in, one that
        // silently changes what a write means in every worker.
        var defaults = sigset_t()
        sigfillset(&defaults)
        code = posix_spawnattr_setsigdefault(&attributes, &defaults)
        guard code == 0 else {
            throw Failure.systemCallFailed("posix_spawnattr_setsigdefault", code: code)
        }
        code = posix_spawnattr_setflags(&attributes,
                                        Int16(POSIX_SPAWN_CLOEXEC_DEFAULT
                                              | POSIX_SPAWN_SETSIGMASK
                                              | POSIX_SPAWN_SETSIGDEF))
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

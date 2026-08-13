import Darwin
import Foundation

/// What a configured `executable` is allowed to become — LAYER ONE of the
/// cross-layer invariant (the 2026-08-05 capabilities design, v4).
///
/// The reader accepted any string and expanded `~`, and nothing downstream
/// searched a PATH: `ProcessControl` calls `posix_spawn`, never
/// `posix_spawnp`. A non-absolute value was therefore resolved by the KERNEL
/// against the child's working directory, which this build deliberately sets to
/// the caller's workspace — so a repository containing a file named `claude`
/// decided which program ran. Reproduced twice, independently.
///
/// The rule, in full:
///
/// ```
///   absolute, or `~/…` expanding to absolute  → frozen into the snapshot
///   a bare name, no slash                     → resolved against
///                                               `ChildEnvironment.reviewedPath`
///                                               ONLY, and frozen absolute
///   anything else — a slash and not absolute,
///   empty, blank, unresolvable                → the ROW is refused by name
/// ```
///
/// The resolution source is the CHILD's reviewed path and never the server's
/// environment, the operator's login shell, `which`, or a Homebrew prefix. A
/// command that resolves for the person who wrote the configuration and not for
/// the worker is precisely the failure `capabilities` exists to surface, and
/// resolving against the server's environment would hide it.
///
/// It resolves ONCE, at load, and the absolute result is what dispatch launches.
/// Validating a name and searching again later is not enough: directory
/// contents change between the two searches, so `capabilities` could inspect one
/// file while `dispatch` launched another.
enum ExecutableResolution {

    /// What a configured spelling came to: an absolute pathname frozen into the
    /// snapshot, or a row that cannot be admitted at all.
    ///
    /// An outcome rather than a typed throw because both halves are ordinary
    /// answers here — refusing a row is not an exception to reading a file, it
    /// is one of the two things reading a row can conclude.
    enum Outcome: Equatable {
        /// The absolute pathname, and WHICH FILE was at it when the snapshot
        /// admitted the row — ADR 007 clause 10's "records its canonical target
        /// and filesystem identity". The identity is what dispatch re-verifies
        /// immediately before the spawn, so that a file replaced at this path
        /// after admission is refused instead of launched.
        ///
        /// Optional because admission deliberately does NOT depend on the file
        /// being there: an absolute path naming nothing is still an admitted
        /// row whose preflight reports `unavailable(absent)`, and making that a
        /// refusal would turn a reportable fact into a rejected configuration.
        /// `nil` therefore means "nothing was at this path when we looked", and
        /// is the one case dispatch has no recorded identity to compare against.
        case frozen(String, FileIdentity?)
        case refused(Refusal)
    }

    /// Why a row's executable cannot enter the snapshot.
    ///
    /// The reason travels into `Configuration.unrunnableBackends` and is
    /// reported by `capabilities` VERBATIM, so these words are part of the
    /// contract rather than a diagnostic somebody may reword freely. Each one
    /// carries the spelling that was written, because a row refused for its
    /// executable is exactly where a person needs to see what they typed.
    enum Refusal: Equatable {
        case empty
        /// A slash, and not absolute. `./claude`, `tools/claude`,
        /// `../bin/claude` cannot be searched on a PATH and there is no stable
        /// base to resolve them against that the owner has defined — and
        /// `capabilities` has no workspace argument, so no truthful row could
        /// ever be written for one. Refused, never resolved.
        case relative(String)
        /// A bare name the worker's own search path does not hold.
        case notOnTheReviewedPath(String)

        var reason: String {
            switch self {
            case .empty:
                "executable is empty"
            case let .relative(spelling):
                "executable = \(spelling) (not absolute, and no stable base to resolve it against)"
            case let .notOnTheReviewedPath(spelling):
                "executable = \(spelling) (no such file in the worker's reviewed search path)"
            }
        }
    }

    /// The absolute pathname this configured spelling is frozen to, or why the
    /// row cannot be admitted at all.
    static func resolving(
        _ configured: String,
        searching path: String = ChildEnvironment.reviewedPath
    ) -> Outcome {
        let expanded = expandingTilde(configured)
        // Checked before anything else: an empty process image must not reach
        // resolution, and it must not reach a spawn either.
        guard !expanded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .refused(.empty)
        }
        // An absolute path is admitted whether or not anything is there — an
        // executable that is absent at load is a PREFLIGHT fact the capability
        // row reports, never a rejected row — so the look here is only ever
        // asked for the identity, and its absence is an ordinary answer.
        if expanded.hasPrefix("/") { return .frozen(expanded, LaunchPreflight.of(expanded).identity) }
        guard !expanded.contains("/") else { return .refused(.relative(configured)) }

        // A bare name, against the CHILD's reviewed path, in order. The first
        // admissible candidate wins and an inadmissible one is SKIPPED rather
        // than fatal — an absent, non-executable or directory entry earlier in
        // the path is not a decision the person who wrote the row made, and
        // stopping there would refuse a command that is really there.
        //
        // Admissible means exactly what the launch preflight would call a
        // candidate, deliberately: two predicates for one question is how a row
        // ends up describing a file the resolver would not have chosen.
        for directory in path.split(separator: ":", omittingEmptySubsequences: true) {
            let candidate = directory.hasSuffix("/")
                ? "\(directory)\(expanded)" : "\(directory)/\(expanded)"
            if case let .candidateByMetadata(identity) = LaunchPreflight.of(candidate) {
                return .frozen(candidate, identity)
            }
        }
        return .refused(.notOnTheReviewedPath(configured))
    }

    /// ADR 005 clause 5: tilde expansion uses the current account's home.
    ///
    /// `~someone/bin/agent` is deliberately NOT expanded — cowork does not
    /// resolve another account's home — so it falls through to the relative
    /// refusal, which is the honest answer for a path nothing here can resolve.
    static func expandingTilde(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return NSHomeDirectory() + String(path.dropFirst(1))
    }
}

/// What a LOOK at a pathname establishes, and nothing more (the 2026-08-05
/// capabilities design, v2).
///
/// `runnable` overstated and is gone. A `stat` establishes that a pathname
/// names an executable file at one instant; macOS can still refuse that image
/// for a no-exec mount, a malformed binary, a missing interpreter or Gatekeeper
/// quarantine, and a look sees none of it. `candidate` is the honest
/// ceiling of what looking buys.
///
/// It is evidence about the PATHNAME and never about the bytes: replacement and
/// symlink races remain, so the claim stops at the name.
enum LaunchPreflight: Equatable {
    /// A candidate, and WHICH FILE was found to be one. The identity travels
    /// with the verdict rather than being fetched by a second `stat`, for the
    /// reason this file already gives about two predicates for one question: a
    /// second look is a second instant, and an identity recorded from it may
    /// describe a file this verdict never saw.
    case candidateByMetadata(FileIdentity)
    case unavailable(Reason)

    /// Why a pathname is not a candidate. A closed vocabulary a caller can
    /// branch on rather than a sentence it has to read.
    enum Reason: String, Equatable {
        /// Nothing is there — the case people actually hit, and the whole value
        /// of the feature. A broken symlink arrives here too, because what the
        /// name leads to is what a launch needs.
        case absent
        /// A directory, a socket, a device: something the name reaches that no
        /// exec can use.
        case notAFile = "not_a_file"
        /// There, and this account may not execute it.
        case notExecutable = "not_executable"
        /// The look itself could not be performed — a directory above the file
        /// this account may not search, most plainly. Kept apart from `absent`
        /// because the two send a person after different problems.
        case couldNotBeExamined = "could_not_be_examined"
    }

    /// The fixed word this observation travels as. The identity deliberately
    /// does NOT appear here: this string is a capability row a caller reads,
    /// and a device and inode say nothing to one while telling anybody who
    /// asks where the file sits on disk.
    var wire: String {
        switch self {
        case .candidateByMetadata: "candidate"
        case let .unavailable(reason): "unavailable(\(reason.rawValue))"
        }
    }

    /// Which file this look found, when it found one at all.
    var identity: FileIdentity? {
        guard case let .candidateByMetadata(identity) = self else { return nil }
        return identity
    }

    /// One point-in-time look at one absolute pathname. No process is started,
    /// nothing is opened, and nothing is written.
    static func of(_ path: String) -> LaunchPreflight {
        var attributes = stat()
        // Following symlinks on purpose: what the name LEADS to is what an exec
        // would use, so a broken link is `absent` rather than a file that is
        // there in a sense nobody can launch.
        guard stat(path, &attributes) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR, ENAMETOOLONG: return .unavailable(.absent)
            default: return .unavailable(.couldNotBeExamined)
            }
        }
        guard (attributes.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            return .unavailable(.notAFile)
        }
        // Asked of the KERNEL rather than computed from the mode bits: the
        // account's groups, an ACL and a read-only or no-exec mount are all
        // things `access` accounts for and a permission arithmetic does not.
        guard access(path, X_OK) == 0 else {
            return .unavailable(.notExecutable)
        }
        return .candidateByMetadata(
            FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                         inode: UInt64(attributes.st_ino)))
    }
}

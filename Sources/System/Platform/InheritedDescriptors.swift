import Darwin

/// Everything a child is to be born holding, stated exhaustively.
///
/// The three standard streams are separate parameters, and none of them has a
/// default. That is the whole design of this type. The spawn underneath sets
/// `POSIX_SPAWN_CLOEXEC_DEFAULT`, which closes every descriptor the spawn does not
/// name — and 0, 1 and 2 are descriptors the spawn does not name. The old build's
/// single site that carried the flag traded an orphaned keeper for a worker that
/// lost stderr to `EBADF` and never said so, because the flag went in and stdio did
/// not come back out. A bare dictionary of descriptors would let the next caller
/// make that same trade in silence; here a caller who wants no stderr has to write
/// the word `closed`.
public struct InheritedDescriptors: Sendable {
    /// One of the child's standard streams: a handle the parent is holding, or
    /// nothing at all.
    public enum Stream: Sendable {
        /// The child receives the parent's handle at this stream's number.
        case inherit(CInt)
        /// The child is born without this number. Writing to it is `EBADF`, and
        /// that is what the caller asked for.
        case closed
    }

    public let standardInput: Stream
    public let standardOutput: Stream
    public let standardError: Stream

    /// Child descriptor number to the parent handle that must arrive there. The
    /// numbers are the child's, not the parent's: a handle that is 19 here can be
    /// asked to be 3 in the child, and usually is.
    public let additional: [CInt: CInt]

    public init(standardInput: Stream,
                standardOutput: Stream,
                standardError: Stream,
                additional: [CInt: CInt]) {
        self.standardInput = standardInput
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.additional = additional
    }

    /// The whole declaration as one child-number-to-parent-handle map.
    ///
    /// The standard streams stop being special here. Below this point there is one
    /// set of descriptors and one calculation over it, which is the point of having
    /// a single spawn: three sites meant three answers to "and what about stdio?",
    /// and they gave three different ones.
    var declared: [CInt: CInt] {
        var declared: [CInt: CInt] = [:]
        let streams: [(CInt, Stream)] = [(0, standardInput), (1, standardOutput), (2, standardError)]
        for (number, stream) in streams {
            if case .inherit(let handle) = stream { declared[number] = handle }
        }
        for (number, handle) in additional { declared[number] = handle }
        return declared
    }
}

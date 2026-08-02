/// The authority a dispatch is given over the filesystem (ADR 014). Every
/// dispatch makes this choice explicitly: there is no way to omit it, so
/// unconfined execution can never be an accidental default.
public enum Workspace: Equatable, Sendable {
    case unconfined
    case granted(path: String)
}

/// A grant that has been resolved: the canonical path, plus the identity of
/// the filesystem object itself. Whoever launches the worker re-verifies that
/// identity, so a directory swapped after resolution is caught rather than
/// trusted by path.
public struct ResolvedWorkspace: Equatable, Sendable {
    public let path: String
    public let identity: FileIdentity

    public init(path: String, identity: FileIdentity) {
        self.path = path
        self.identity = identity
    }
}

/// What makes a directory *that* directory, rather than whatever now answers
/// to its name.
public struct FileIdentity: Equatable, Sendable {
    public let device: UInt64
    public let inode: UInt64

    public init(device: UInt64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }
}

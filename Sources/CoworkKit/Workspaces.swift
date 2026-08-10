import Darwin
import Foundation

/// Turns a caller's workspace choice into a grant, or refuses it. Resolution
/// happens before the worker exists, so an unusable grant ends the dispatch
/// before any task content is disclosed (ADR 014 clause 2).
public protocol Workspaces: Sendable {
    /// `nil` when the caller asked for no directory action: there is nothing to
    /// open and nothing to hold.
    ///
    /// A grant that comes back holding a directory open is the CALLER's to
    /// close. It cannot be released here — the kernel still reads it while the
    /// spawn runs — so resolution hands the handle over rather than dropping it.
    func resolve(_ workspace: Workspace) throws -> ResolvedWorkspace?
}

/// The real one: canonicalise, open the directory, and read what it is
/// from the descriptor that is now held.
public struct FileSystemWorkspaces: Workspaces {
    public enum Unusable: Error, Equatable {
        case notAbsolute(path: String)
        case notADirectory(path: String)
        case unreachable(path: String)
        case provisionedReachedResolution
    }

    public init() {}

    public func resolve(_ workspace: Workspace) throws -> ResolvedWorkspace? {
        let path: String
        switch workspace {
        case .unconfined:
            return nil
        case .provisioned:
            // Provisioning is dispatcher work. Treat a leak as a distinct
            // defect rather than silently widening it into no directory action.
            throw Unusable.provisionedReachedResolution
        case let .granted(granted):
            guard granted.hasPrefix("/") else {
                throw Unusable.notAbsolute(path: granted)
            }
            path = granted
        }

        let canonical = URL(fileURLWithPath: path)
            .standardizedFileURL.resolvingSymlinksInPath()

        // The name is used exactly once, here, and never again. Everything
        // after this point is about the object this returned, so a directory
        // renamed away a microsecond later takes the worker with it instead of
        // leaving whatever moved into its place to answer for it.
        //
        // `O_DIRECTORY` is also the check: the kernel refuses a file with
        // `ENOTDIR`, which is a stronger answer than asking and then opening.
        // `O_CLOEXEC` because the chdir happens before `exec` — the child is
        // moved by this descriptor and must not then inherit it.
        let opened = open(canonical.path, O_DIRECTORY | O_CLOEXEC)
        let whyNot = errno
        guard opened >= 0 else {
            throw whyNot == ENOTDIR ? Unusable.notADirectory(path: path)
                                    : Unusable.unreachable(path: path)
        }
        // Taken over immediately, before anything below can throw. A failure
        // between the `open` and an owner would be a descriptor with nobody
        // left to close it.
        let directory = OpenDirectory(opened)

        // `fstat` on the descriptor itself, never `stat` on the name. From the
        // name this would record the identity of whatever answers to that
        // string at this instant, which is a claim about a lookup rather than
        // about the directory the worker is going into.
        var attributes = stat()
        guard directory.whileOpen({ fstat($0, &attributes) }) == 0 else {
            throw Unusable.unreachable(path: path)
        }

        return ResolvedWorkspace(
            path: canonical.path,
            identity: FileIdentity(device: UInt64(UInt32(bitPattern: attributes.st_dev)),
                                   inode: UInt64(attributes.st_ino)),
            directory: directory)
    }
}

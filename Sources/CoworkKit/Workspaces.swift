import Foundation

/// Turns a caller's workspace choice into a grant, or refuses it. Resolution
/// happens before the worker exists, so an unusable grant ends the dispatch
/// before any task content is disclosed (ADR 014 clause 2).
public protocol Workspaces: Sendable {
    /// `nil` for unconfined: there is nothing to resolve and nothing to verify.
    func resolve(_ workspace: Workspace) throws -> ResolvedWorkspace?
}

/// The real one: expand, canonicalise, open as a directory, and record what
/// the directory actually is.
public struct FileSystemWorkspaces: Workspaces {
    public enum Unusable: Error, Equatable {
        case notADirectory(path: String)
        case unreachable(path: String)
    }

    public init() {}

    public func resolve(_ workspace: Workspace) throws -> ResolvedWorkspace? {
        guard case let .granted(path) = workspace else { return nil }

        let canonical = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDirectory) else {
            throw Unusable.unreachable(path: path)
        }
        guard isDirectory.boolValue else {
            throw Unusable.notADirectory(path: path)
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: canonical.path)
        guard let device = attributes[.systemNumber] as? UInt64,
              let inode = attributes[.systemFileNumber] as? UInt64
        else {
            throw Unusable.unreachable(path: path)
        }

        return ResolvedWorkspace(path: canonical.path,
                                 identity: FileIdentity(device: device, inode: inode))
    }
}

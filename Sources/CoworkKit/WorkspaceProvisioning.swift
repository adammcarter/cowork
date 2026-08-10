import Foundation

private func unimplemented() -> Never {
    fatalError("unimplemented()")
}

public struct ProvisionedWorkspace: Sendable, Equatable {
    public let id: DispatchID
    public let path: URL
    public let identity: FileIdentity
}

public enum Reclamation: Sendable, Equatable {
    case removed
    case refusedBoundary
    case refusedNotCondemned
    case mismatch(repaired: Bool)
}

public struct WorkspaceRoot: Sendable {
    public init(at root: URL) throws {
        unimplemented()
    }

    public func provision(for id: DispatchID) throws -> ProvisionedWorkspace {
        unimplemented()
    }

    public func rollback(_ w: ProvisionedWorkspace) -> Reclamation {
        unimplemented()
    }

    public func reclaim(_ w: ProvisionedWorkspace) -> Reclamation {
        unimplemented()
    }

    public func sweep() -> [Reclamation] {
        unimplemented()
    }
}

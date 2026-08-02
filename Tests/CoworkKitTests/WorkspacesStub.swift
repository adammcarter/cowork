import CoworkKit

/// Resolves workspaces without a filesystem. Whether a real directory can be
/// opened is FileSystemWorkspacesTests' subject; a dispatch test only cares
/// what the dispatcher does with the answer.
struct WorkspacesStub: Workspaces {
    enum Refusal: Error, Equatable { case unusable }

    /// Every grant resolves to this, whatever path was asked for. `nil` means
    /// resolution refuses.
    var resolvesTo: ResolvedWorkspace? = ResolvedWorkspace(
        path: "/canonical/granted",
        identity: FileIdentity(device: 1, inode: 2))

    func resolve(_ workspace: Workspace) throws -> ResolvedWorkspace? {
        guard case .granted = workspace else { return nil }
        guard let resolvesTo else { throw Refusal.unusable }
        return resolvesTo
    }
}

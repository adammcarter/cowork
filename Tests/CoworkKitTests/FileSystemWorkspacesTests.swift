import CoworkKit
import Foundation
import Testing

/// Turning a caller's path into a grant. A real filesystem is the subject
/// here, so these tests use one.
@Suite
struct FileSystemWorkspacesTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("workspaces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @Test func `resolves a real directory to its canonical path and identity`() throws {
        let resolved = try #require(try FileSystemWorkspaces().resolve(.granted(path: directory.path)))

        #expect(resolved.path == directory.resolvingSymlinksInPath().path)
        #expect(resolved.identity.inode != 0)
    }

    @Test func `resolves a path through symlinks and traversal to the same grant`() throws {
        let indirect = directory.path + "/./" + ".."
            + "/" + directory.lastPathComponent

        let direct = try #require(try FileSystemWorkspaces().resolve(.granted(path: directory.path)))
        let viaTraversal = try #require(try FileSystemWorkspaces().resolve(.granted(path: indirect)))

        #expect(direct == viaTraversal, "the same directory is the same grant, however it is spelt")
    }

    @Test func `resolves unconfined to no grant at all`() throws {
        #expect(try FileSystemWorkspaces().resolve(.unconfined) == nil)
    }

    @Test func `refuses provisioned as typed unusable rather than resolving it to nil`() {
        do {
            let resolved = try FileSystemWorkspaces().resolve(.provisioned)
            Issue.record("provisioned leaked into the resolver and became \(String(describing: resolved))")
        } catch is FileSystemWorkspaces.Unusable {
            // The typed refusal is the contract. Provisioning belongs to the
            // dispatcher and must never collapse here into an unconfined nil.
        } catch {
            Issue.record("the resolver threw an untyped error: \(error)")
        }
    }

    @Test(arguments: ["foo/bar", ".", "~/x", "~"])
    func `refuses every non-absolute granted path before expansion`(path: String) {
        #expect(throws: FileSystemWorkspaces.Unusable.notAbsolute(path: path)) {
            try FileSystemWorkspaces().resolve(.granted(path: path))
        }
    }

    @Test func `refuses a path that is not there`() {
        #expect(throws: FileSystemWorkspaces.Unusable.unreachable(path: directory.path + "/absent")) {
            try FileSystemWorkspaces().resolve(.granted(path: directory.path + "/absent"))
        }
    }

    @Test func `refuses a path that is a file rather than a directory`() throws {
        let file = directory.appendingPathComponent("a-file")
        try Data().write(to: file)

        #expect(throws: FileSystemWorkspaces.Unusable.notADirectory(path: file.path)) {
            try FileSystemWorkspaces().resolve(.granted(path: file.path))
        }
    }

    @Test func `tells two different directories apart by identity`() throws {
        let other = directory.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

        let first = try #require(try FileSystemWorkspaces().resolve(.granted(path: directory.path)))
        let second = try #require(try FileSystemWorkspaces().resolve(.granted(path: other.path)))

        #expect(first.identity != second.identity)
    }
}

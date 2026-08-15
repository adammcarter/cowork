@testable import CoworkKit
import Foundation
import Testing

/// A global role file carries the same authority as the configuration, so it
/// answers to the same integrity rule.
///
/// **ADR 005 clause 6, verbatim:** *"Trusted global inputs must remain
/// user-controlled. The global configuration **and global role files** must be
/// owned by the current UID and must not be group- or world-writable."*
///
/// The configuration half was enforced from the start — `ConfigurationSource`
/// walks from `/` and checks every ancestor for owner and mode. The role half
/// was not. A role file was checked for being a symlink, a regular file, small
/// enough and valid UTF-8, and **for nothing at all about who may write it**.
///
/// It is the one trusted input that reaches BOTH ends of the system:
///
/// ```
///   the tool description    the orchestrating model reads it when it decides
///                           what to do next
///   the standing prose      ADR 025 delivers it to the WORKER verbatim, on
///                           every turn
/// ```
///
/// So anything that could rewrite one file could write instructions to both
/// ends of a conversation cowork is supposed to be the honest broker of.
///
/// **Project roles are deliberately excluded**, and the last test says so. Their
/// directory is untrusted by design and gated by ADR 013 clause 8 — the user
/// enables a project by name — and a checkout that happens to be group-writable
/// is an ordinary thing that gate already accounts for. Being stricter here
/// than the clause asks would refuse normal work.
@Suite
struct AGlobalRoleIsAsTrustedAsTheConfigurationTests {
    private let directory: URL

    init() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("roles-integrity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// One usable role file, and whatever mode the test is about.
    @discardableResult
    private func role(_ name: String, mode: Int16? = nil) throws -> URL {
        let file = directory.appendingPathComponent("\(name).role")
        try """
        name = "\(name)"
        description = "The \(name) role."

        [[slot]]
        name = "brief"
        description = "What to do."
        ---
        Do this: {brief}
        """.write(to: file, atomically: true, encoding: .utf8)
        if let mode {
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: mode)], ofItemAtPath: file.path)
        }
        return file
    }

    private func served(_ origin: Role.Origin) -> RoleSnapshot {
        Roles.read(directory: directory.path, origin: origin)
    }

    // MARK: The rule

    @Test func `a global role anyone in the group could rewrite is refused`() throws {
        try role("shared", mode: 0o664)
        let snapshot = served(.global)

        #expect(snapshot.roles.isEmpty, """
        a group-writable global role was served. It becomes both a tool description the \
        orchestrator reads and standing prose the worker is handed verbatim, so whoever may \
        write it may instruct both ends.
        """)
        let why = snapshot.rejected.first?.why ?? ""
        #expect(why.contains("role.writable-by-another"),
                "and it is refused BY NAME rather than passed over: \(why)")
        #expect(why.contains("0664"), "naming the mode it found: \(why)")
    }

    @Test func `a global role the world could rewrite is refused`() throws {
        try role("public", mode: 0o666)
        let snapshot = served(.global)

        #expect(snapshot.roles.isEmpty)
        #expect(snapshot.rejected.first?.why.contains("role.writable-by-another") == true)
    }

    @Test func `an ordinary global role is still served`() throws {
        // The positive control, and it is not decoration: without it the two
        // tests above could be satisfied by refusing every global role, which
        // would pass both and delete the feature.
        try role("private", mode: 0o644)
        let snapshot = served(.global)

        #expect(snapshot.roles.count == 1, "a 0644 role is exactly what the clause permits")
        #expect(snapshot.rejected.isEmpty)
    }

    @Test func `the refusal names the file rather than failing the whole directory`() throws {
        // ADR 013's own rule: one broken role is reported by name and the rest
        // are served. An integrity refusal is not a reason to lose the roles
        // beside it.
        try role("sound", mode: 0o644)
        try role("loose", mode: 0o666)
        let snapshot = served(.global)

        #expect(snapshot.roles.map(\.name) == ["sound"], "the sound role is still served")
        #expect(snapshot.rejected.count == 1, "and exactly one is reported")
        #expect(snapshot.rejected.first?.file.contains("loose") == true,
                "named, so a reader knows which file to fix")
    }

    // MARK: What the clause deliberately does NOT cover

    @Test func `a project role is not held to the global rule`() throws {
        // ADR 005 clause 6 says GLOBAL configuration and GLOBAL role files. A
        // project's roles are untrusted by design and gated by ADR 013 clause 8
        // instead — the user enables that project by name. A checkout that is
        // group-writable is ordinary, and refusing it here would be stricter
        // than any decision taken.
        try role("teamwide", mode: 0o664)
        let snapshot = served(.project)

        #expect(snapshot.roles.count == 1, """
        a project role was refused for a mode the global rule cares about. The project gate is \
        the user enabling the project, not the file's group bit.
        """)
        #expect(snapshot.rejected.isEmpty)
    }
}

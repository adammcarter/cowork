import CoworkKit
import Foundation
import Testing

/// **What a directory of `.role` files becomes, and what it refuses**
/// (ADR 013 clauses 7, 8 and 10).
///
/// ```
///   review.role  ──┐
///   plan.role    ──┼──►  one snapshot, taken ONCE     role_plan · role_review
///   broken.role  ──┘     sorted, stable, reported     broken.role: why
///   README.md            passed over in silence
/// ```
///
/// The rule every arm here shares is that a role cowork will not serve is
/// SAID rather than dropped. A tool the caller cannot find, with nothing
/// anywhere saying it was meant to be there, is the same failure as a dispatch
/// record nobody can read being passed over.
@Suite
struct ARoleDirectoryFailsClosedTests {

    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("roles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @discardableResult
    private func write(_ file: String, _ text: String) throws -> URL {
        let path = directory.appendingPathComponent(file)
        try text.write(to: path, atomically: true, encoding: .utf8)
        return path
    }

    private func role(_ name: String, slot: String = "brief") -> String {
        """
        name = "\(name)"
        description = "The \(name) role."

        [[slot]]
        name = "\(slot)"
        description = "What to do."
        ---
        Do this: {\(slot)}
        """
    }

    private func read(_ origin: Role.Origin = .global) -> RoleSnapshot {
        Roles.read(directory: directory.path, origin: origin)
    }

    // MARK: What is served

    @Test func `serves every role file, sorted, and passes over what is not one`() throws {
        try write("review.role", role("review"))
        try write("plan.role", role("plan"))
        try write("README.md", "not a role at all")
        try write("review.role.bak", role("stale"))

        let snapshot = read()

        #expect(snapshot.roles.map(\.tool) == ["role_plan", "role_review"], """
        sorted by the tool name a client sees, so two runs list them the same way: \
        \(snapshot.roles.map(\.tool))
        """)
        #expect(snapshot.rejected.isEmpty, """
        a file that is not a role is somebody else's file, not a broken role: \
        \(snapshot.rejected.map(\.line))
        """)
    }

    @Test func `finds a role by the tool it becomes`() throws {
        try write("review.role", role("review"))

        #expect(read().role(tool: "role_review")?.name == "review")
        #expect(read(.project).role(tool: "project_role_review")?.name == "review")
        #expect(read().role(tool: "role_absent") == nil)
    }

    @Test func `answers nothing at all for a directory that is not there`() throws {
        let snapshot = Roles.read(directory: directory.appendingPathComponent("nowhere").path,
                                  origin: .global)

        #expect(snapshot.roles.isEmpty)
        #expect(snapshot.rejected.isEmpty, """
        a user with no roles has no roles, and that is not a fault to report: \
        \(snapshot.rejected.map(\.line))
        """)
    }

    // MARK: What is refused, and said

    @Test func `reports a broken role by name and serves the rest`() throws {
        try write("good.role", role("good"))
        try write("broken.role", "name = \"broken\"\nno separator here\n")

        let snapshot = read()

        #expect(snapshot.roles.map(\.name) == ["good"], """
        one broken file must not cost the user every other role: \(snapshot.roles.map(\.name))
        """)
        #expect(snapshot.rejected.map(\.file) == ["broken.role"])
        #expect(snapshot.rejected.first?.why.contains("role.") == true, """
        a rejection carries cowork's own word for the fault: \(snapshot.rejected.map(\.why))
        """)
    }

    /// Fails closed, and BOTH ways. Serving whichever file the sort reached
    /// first would make the answer to "what does `role_review` do" depend on a
    /// filename rather than on a decision anybody made.
    @Test func `refuses both files when two of them claim one name`() throws {
        try write("a.role", role("review", slot: "brief"))
        try write("b.role", role("review", slot: "target"))
        try write("untouched.role", role("untouched"))

        let snapshot = read()

        #expect(snapshot.roles.map(\.name) == ["untouched"], """
        a name claimed twice is served for neither claimant: \(snapshot.roles.map(\.name))
        """)
        #expect(snapshot.rejected.count == 1, """
        one report per duplicated NAME, because the fault is the name and not the file: \
        \(snapshot.rejected.map(\.line))
        """)
        #expect(snapshot.rejected.first?.why.contains("duplicate-name") == true)
    }

    /// A role directory may be a project's, which arrives with a cloned
    /// repository. A link there would let something outside the project decide
    /// which bytes become a tool description the orchestrating model reads.
    @Test func `refuses a role file that is a symlink rather than following it`() throws {
        let real = try write("elsewhere.hidden", role("planted"))
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("link.role"), withDestinationURL: real)

        let snapshot = read()

        #expect(snapshot.roles.isEmpty, """
        a link was followed out of the role directory: \(snapshot.roles.map(\.name))
        """)
        #expect(snapshot.rejected.first?.why.contains("symlink") == true, """
        the refusal does not say a link is what was there: \(snapshot.rejected.map(\.why))
        """)
    }

    @Test func `refuses a file past the ceiling before reading it whole`() throws {
        try write("huge.role", role("huge")
            + String(repeating: "x", count: Roles.fileCeilingBytes))

        let snapshot = read()

        #expect(snapshot.roles.isEmpty)
        #expect(snapshot.rejected.first?.why.contains("file-too-large") == true, """
        \(snapshot.rejected.map(\.why))
        """)
    }

    // MARK: A project's roles are read only when the USER enabled that project

    /// Clause 8, and it is the whole of the project-role trust boundary: a
    /// repository full of templates reaches nothing until somebody who is not
    /// the repository says so, in the user's own global configuration.
    @Test func `reads no project roles until the user enables that project`() throws {
        #expect(Roles.projectRoles(root: "/tmp/some-repo", trusted: []) == nil)
        #expect(Roles.projectRoles(root: "/tmp/some-repo", trusted: ["/tmp/other-repo"]) == nil, """
        trusting one project must not trust its neighbour
        """)
    }

    @Test func `points at the enabled project's own role directory`() throws {
        let root = directory.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let found = Roles.projectRoles(root: root.path, trusted: [root.path])

        #expect(found?.hasSuffix("/.cowork/roles") == true, """
        the directory within a trusted project is cowork's and not the project's to choose: \
        \(found ?? "nil")
        """)
    }

    /// A trust list is a decision about a DIRECTORY, never about a spelling.
    /// `/tmp/x` and `/private/tmp/x` are one project on this machine, and a
    /// user who wrote either meant the same one.
    @Test func `matches a trusted project by its canonical path, not its spelling`() throws {
        let root = directory.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("link-to-repo")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)

        #expect(Roles.projectRoles(root: link.path, trusted: [root.path]) != nil, """
        a project reached through a link is the same project the user trusted
        """)
        #expect(Roles.projectRoles(root: root.path, trusted: [link.path]) != nil, """
        and a trust entry written as a link names the same project too
        """)
    }
}

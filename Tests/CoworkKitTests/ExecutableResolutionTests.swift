@testable import CoworkKit
import Foundation
import Testing

/// LAYER ONE of the cross-layer invariant (the 2026-08-05 capabilities design,
/// v4): what a configured `executable` is allowed to become.
///
/// The reader accepted any string and expanded `~`, and nothing downstream
/// searched a PATH — `ProcessControl` calls `posix_spawn`, never
/// `posix_spawnp` — so a non-absolute value was resolved by the KERNEL against
/// the child's working directory, which this build deliberately sets to the
/// caller's workspace. A repository containing a file named `claude` therefore
/// decided which program ran.
///
/// The rule this suite pins:
///
///     absolute (or `~/…` expanding to absolute)  → frozen into the snapshot
///     a bare name, no slash                      → resolved against
///                                                  `ChildEnvironment.reviewedPath`
///                                                  ONLY, and frozen absolute
///     anything else — a slash and not absolute,
///     empty, blank, unresolvable                 → the ROW is refused by name
///
/// Refused BY NAME rather than by refusing the file: the name stays in
/// `unrunnableBackends` with its reason, exactly as an unbuildable
/// `task_delivery` already does, so a dispatch to it can say why and a
/// capability row can report `configuration: rejected(reason)` verbatim. A user
/// with four backends does not lose the three that work because the fourth
/// names a command the worker's own search path does not hold.
///
/// The resolution source is the CHILD's reviewed path and never the server's
/// environment, the operator's login shell, `which`, or a Homebrew prefix. That
/// is the whole point: a command that resolves for the person who wrote the
/// config and not for the worker is precisely the failure `capabilities`
/// exists to surface, and resolving against the server's environment would
/// hide it.
//: @use-case:dispatch.launch.a_configured_executable_is_frozen_absolute_or_the_row_is_refused
@Suite
struct ExecutableResolutionTests {

    private func read(_ text: String) throws -> Configuration {
        try Configuration.read(try CoworkTOML.read(text))
    }

    /// One ordinary CLI row, varying only in what it names as its executable.
    private func row(_ executable: String, named name: String = "agent") -> String {
        """
        [cli.\(name)]
        executable = "\(executable)"
        args = ["{task}"]
        task_delivery = "argv"
        """
    }

    // MARK: What survives into the snapshot

    @Test func `keeps an absolute executable as the frozen launch path`() throws {
        let file = try read(row("/bin/sh"))

        #expect(file.backends["agent"]?.executable == "/bin/sh")
        #expect(file.unrunnableBackends["agent"] == nil)
    }

    @Test func `expands a tilde executable before admitting it`() throws {
        // Absolute after expansion, so it is admitted — existence is NOT the
        // reader's question. An accepted pathname that is absent is still
        // accepted for this snapshot and reported as `unavailable(absent)` by
        // the launch preflight, which is a different fact from a configuration
        // the reader would not stand behind.
        let file = try read(row("~/tools/agent"))

        #expect(file.backends["agent"]?.executable == NSHomeDirectory() + "/tools/agent")
    }

    @Test func `resolves a bare name against the reviewed child path`() throws {
        // `sh` is in `/bin` and not in `/usr/bin`, which comes first in
        // `ChildEnvironment.reviewedPath` — so this also pins that an absent
        // candidate in an earlier reviewed directory does not stop a later one
        // being chosen.
        let file = try read(row("sh"))

        #expect(file.backends["agent"]?.executable == "/bin/sh",
                "a bare name is frozen to the file the CHILD's search path names")
        #expect(file.unrunnableBackends["agent"] == nil)
    }

    @Test func `rejects a bare name the reviewed path does not hold`() throws {
        // A command that lives in the operator's shell — a Homebrew prefix, a
        // version manager's shim — resolves for the person who wrote the row
        // and not for the worker. Rejected rather than silently bound to a path
        // the worker cannot reach.
        let file = try read(row("cowork-red-no-such-command"))

        #expect(file.backends["agent"] == nil,
                "an unresolvable bare name must never survive admission")
        #expect(file.unrunnableBackends["agent"] != nil,
                "the NAME stays, with its reason — a dispatch to it must say why")
    }

    @Test(arguments: ["./agent", "tools/agent", "../bin/agent", "a/b/agent",
                      "./tools/../agent", "~notauser/bin/agent"])
    func `rejects a relative path that contains a slash`(executable: String) throws {
        // There is no stable base to resolve these against and none the owner
        // has defined, and `capabilities` has no workspace argument — so no
        // truthful row could ever be written for one. Refused, never resolved.
        let file = try read(row(executable))

        #expect(file.backends["agent"] == nil)
        #expect(file.unrunnableBackends["agent"] != nil)
    }

    @Test(arguments: ["", " ", "\t", "   \t "])
    func `rejects an empty or blank executable`(executable: String) throws {
        let file = try read(row(executable))

        #expect(file.backends["agent"] == nil,
                "an empty process image must not reach resolution or spawn")
        #expect(file.unrunnableBackends["agent"] != nil)
    }

    // MARK: The invariant over a whole file

    @Test func `leaves no accepted backend holding a non-absolute executable`() throws {
        // The property, over a file mixing every shape at once: whatever the
        // reader decided row by row, nothing NON-ABSOLUTE is in `backends`
        // afterwards. This is the statement the spawn seam is entitled to
        // assume — and, because it is only an assumption, the statement layer
        // two independently re-checks.
        let file = try read([
            row("/bin/sh", named: "absolute"),
            row("sh", named: "bare"),
            row("./agent", named: "dotted"),
            row("tools/agent", named: "nested"),
            row("cowork-red-no-such-command", named: "missing"),
            row("~/tools/agent", named: "tilde"),
        ].joined(separator: "\n\n"))

        for (name, descriptor) in file.backends {
            #expect(descriptor.executable.hasPrefix("/"),
                    "\(name) was admitted with a process image the workspace can capture")
        }
        #expect(file.backends.keys.sorted() == ["absolute", "bare", "tilde"])
        #expect(file.unrunnableBackends.keys.sorted() == ["dotted", "missing", "nested"])
    }

    @Test func `refuses only the row, never the whole file`() throws {
        // A user with a working backend does not lose it because another row
        // names a command their worker's search path does not hold. Same
        // discipline as a `task_delivery` this build cannot carry.
        let file = try read(row("/bin/sh", named: "works") + "\n\n"
            + row("./agent", named: "captured"))

        #expect(file.backends["works"]?.executable == "/bin/sh")
        #expect(file.backends["captured"] == nil)
        #expect(file.unrunnableBackends["captured"] != nil)
    }
}
//: @use-case:end dispatch.launch.a_configured_executable_is_frozen_absolute_or_the_row_is_refused

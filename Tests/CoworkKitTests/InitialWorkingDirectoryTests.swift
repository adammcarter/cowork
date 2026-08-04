@testable import CoworkKit
import Darwin
import Foundation
import Testing

/// Where a worker starts, and what cowork may say about it.
///
/// The grant was resolved by path, its device and inode recorded, and then the
/// child was started **by path again** — so the identity was decorative and a
/// directory replaced in between was not noticed. The third instance in this
/// codebase of a value captured, persisted, and read by nobody.
///
/// The fix is not to check the identity harder. It is to stop using the name:
/// hold the directory itself from resolution through to the spawn and put the
/// child into that OBJECT. The swap stops being something to detect and becomes
/// something that cannot happen. Proven in a throwaway spike before this suite
/// was written — a renamed directory with a decoy at its old path, and the child
/// landed in the original.
///
/// And the words shrink to fit. Cowork establishes where the child was when
/// `exec` began. Not where it is now — the executable may `chdir` and cowork has
/// no reach past `exec` — and not that it is confined, which it never was.
//: @use-case:dispatch.start.the_workspace_grant_becomes_the_workers_working_directory
@Suite
struct InitialWorkingDirectoryTests {
    private let root: URL
    private let stage: URL

    init() throws {
        let unique = UUID().uuidString
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("iwd-records-\(unique)")
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("iwd-stage-\(unique)")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
    }

    private func directory(_ name: String) throws -> URL {
        let url = stage.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A worker that reports where it actually is, so the assertion is about
    /// the child's own view rather than about what cowork intended.
    private func dispatcher(_ registry: Registry,
                            control: some ProcessControl = RealProcessControl()) -> Dispatcher {
        let backend = Descriptor(executable: "/bin/sh", arguments: ["-c", "pwd"],
                                 taskDelivery: .argv)
        return Dispatcher(configuration: Configuration(backends: ["reporter": backend]),
                          registry: registry,
                          control: control,
                          events: { RealProcessEventSource() },
                          workspaces: FileSystemWorkspaces())
    }

    private func registry() throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root),
                 owner: Epoch(value: "epoch-iwd"))
    }

    /// Whatever the worker printed, with the `/private` prefix macOS puts in
    /// front of the temporary directory folded away — a fact about the platform
    /// and not about this behaviour.
    private func landed(_ record: DispatchRecord?) -> String {
        real((record?.output?.standardOutput.text ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func real(_ path: String) -> String {
        path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    // MARK: Where the worker starts

    @Test func `a worker starts in the directory it was granted`() async throws {
        let granted = try directory("granted")
        let registry = try registry()
        let id = try await dispatcher(registry).dispatch(
            task: "go", backend: "reporter", workspace: .granted(path: granted.path))

        let record = await registry.wait(id, for: .seconds(15))

        #expect(landed(record) == real(granted.path))
    }

    @Test func `a directory replaced after resolution does not redirect the worker`() async throws {
        // The defect, end to end. Between resolving the grant and spawning, the
        // granted directory is renamed away and a decoy is put at its path. A
        // build that starts the child by NAME lands it in the decoy; one that
        // holds the directory itself lands it in the original, wherever that
        // has been moved to.
        let granted = try directory("granted")
        let decoy = try directory("decoy")
        let moved = stage.appendingPathComponent("moved")

        let registry = try registry()
        let control = SwappingTheDirectory(granted: granted, decoy: decoy, moved: moved)
        let id = try await dispatcher(registry, control: control).dispatch(
            task: "go", backend: "reporter", workspace: .granted(path: granted.path))

        let record = await registry.wait(id, for: .seconds(15))

        #expect(control.swapped, "the test proved nothing if the swap never happened")
        #expect(landed(record) == real(moved.path),
                "the worker followed the directory it was given, not the name it had")
        #expect(landed(record) != real(granted.path),
                "and the decoy now answering to that name got nothing")
    }

    // MARK: What the record is allowed to say

    @Test func `the identity recorded is the directory's own, not a path's`() async throws {
        // Under a swap, because without one this cannot fail: an unmoved
        // directory gives the same answer to `stat` on its name as to `fstat`
        // on its handle. The swap is what separates "the thing we opened" from
        // "whatever answers to that string now".
        let granted = try directory("granted")
        let decoy = try directory("decoy")
        let moved = stage.appendingPathComponent("moved")
        var original = stat(), imposter = stat()
        #expect(stat(granted.path, &original) == 0)
        #expect(stat(decoy.path, &imposter) == 0)

        let registry = try registry()
        let control = SwappingTheDirectory(granted: granted, decoy: decoy, moved: moved)
        let id = try await dispatcher(registry, control: control).dispatch(
            task: "go", backend: "reporter", workspace: .granted(path: granted.path))
        let record = await registry.wait(id, for: .seconds(15))

        let identity = try #require(record?.workspace?.identity)
        #expect(identity.inode == UInt64(original.st_ino),
                "the directory cowork opened, not the one now wearing its name")
        #expect(identity.inode != UInt64(imposter.st_ino))
    }

    @Test func `an unconfined dispatch says no directory action was applied`() async throws {
        // NOT "unconfined" — that word claims something about the worker's
        // authority, and cowork establishes nothing of the kind. What it knows
        // is narrower and duller: it applied no directory-changing action.
        let registry = try registry()
        let id = try await dispatcher(registry).dispatch(
            task: "go", backend: "reporter", workspace: .unconfined)

        let record = await registry.wait(id, for: .seconds(15))

        #expect(record?.state == .succeeded)
        #expect(record?.workspace == nil, "nothing was granted, so nothing is recorded as granted")

        // And the line a caller actually reads. The MCP schema description and
        // the refusal message dropped this word; the rendered status did not,
        // which left the claim alive on the one surface most people see.
        // "Unconfined" says something about the worker's AUTHORITY — that it is
        // loose on the machine by grant. Cowork established nothing of the kind.
        // It applied no directory-changing action, and whatever the worker can
        // reach it could reach anyway.
        let rendered = try Status(records: FileSystemDispatchRecords(root: root)).of(id).rendered
        #expect(!rendered.contains("unconfined"))
    }
}
//: @use-case:end dispatch.start.the_workspace_grant_becomes_the_workers_working_directory

/// Renames the granted directory away and puts a decoy at its path, in the
/// window between resolution and the spawn.
///
/// A decorator rather than a fake: the real spawn still happens, because the
/// question is where a REAL child lands and no stand-in can answer that.
private final class SwappingTheDirectory: ProcessControl, @unchecked Sendable {
    private let real = RealProcessControl()
    private let granted: URL, decoy: URL, moved: URL
    private(set) var swapped = false

    init(granted: URL, decoy: URL, moved: URL) {
        self.granted = granted; self.decoy = decoy; self.moved = moved
    }

    func spawn(_ invocation: Invocation, in workspace: ResolvedWorkspace?,
               environment: [String: String],
               stdio: (input: Pipe, output: Pipe, errors: Pipe)) throws -> pid_t {
        if !swapped {
            try? FileManager.default.moveItem(at: granted, to: moved)
            try? FileManager.default.moveItem(at: decoy, to: granted)
            swapped = FileManager.default.fileExists(atPath: moved.path)
        }
        return try real.spawn(invocation, in: workspace, environment: environment, stdio: stdio)
    }

    func statusWithoutReaping(_ pid: pid_t, blocking: Bool) throws -> siginfo_t? {
        try real.statusWithoutReaping(pid, blocking: blocking)
    }
    func signalGroup(_ group: pid_t, _ signal: Int32) -> Int32 { real.signalGroup(group, signal) }
    func groupIsGone(_ group: pid_t) -> Bool { real.groupIsGone(group) }
    func reap(_ pid: pid_t) throws -> Int32 { try real.reap(pid) }
}

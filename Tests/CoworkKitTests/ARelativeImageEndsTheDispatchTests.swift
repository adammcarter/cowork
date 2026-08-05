@testable import CoworkKit
import Foundation
import Testing

/// What reaching the layer-two guard COSTS, once a dispatch already exists.
///
/// A `Descriptor` built directly — the shape a pre-fix snapshot, an internal
/// constructor, a restored record or any future route that skips configuration
/// leaves behind — carries a bare `claude` into a dispatch whose workspace
/// holds a file of that name. The reader is not in this path at all, which is
/// the point: layer one cannot defend a snapshot it never read.
///
/// Three things have to be true together and none of them implies another:
///
/// ```
///   the caller is told the WORKER COULD NOT BE STARTED    a launch fault,
///                                                          never a verdict
///                                                          about a worker
///   the record ENDS                                        not left `launching`
///                                                          for a worker that
///                                                          will never report
///   nothing in the workspace ran                           no sentinel, and
///                                                          no success
/// ```
///
/// The last one is what makes this a security test rather than an error-message
/// test. A build that spawns the impostor, notices afterwards and records a
/// failure has still executed workspace-controlled code.
//: @use-case:dispatch.launch.a_refused_launch_ends_the_dispatch_rather_than_the_server
@Suite
struct ARelativeImageEndsTheDispatchTests {
    private let stage: URL
    private let workspace: URL
    private let sentinel: URL
    private let recordsRoot: URL

    init() throws {
        let unique = UUID().uuidString
        stage = FileManager.default.temporaryDirectory
            .appendingPathComponent("relative-image-\(unique)")
        workspace = stage.appendingPathComponent("workspace")
        sentinel = stage.appendingPathComponent("sentinel")
        recordsRoot = stage.appendingPathComponent("dispatches")

        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let impostor = workspace.appendingPathComponent("claude")
        try """
        #!/bin/sh
        printf 'CAPABILITY JOURNEY: the impostor ran\\n'
        : > '\(sentinel.path)'
        """.write(to: impostor, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: impostor.path)
    }

    private func dispatcher(_ registry: Registry) -> Dispatcher {
        // Built by hand, below the reader — exactly what a snapshot loaded
        // before the fix still contains.
        let backend = Descriptor(executable: "claude", arguments: ["{task}"], taskDelivery: .argv)
        return Dispatcher(configuration: Configuration(backends: ["captured": backend]),
                          registry: registry)
    }

    @Test func `ends the dispatch instead of running what the workspace chose`() async throws {
        let records = try FileSystemDispatchRecords(root: recordsRoot)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-relative-image"))

        var thrown: Dispatcher.Failure?
        do {
            _ = try await dispatcher(registry).dispatch(
                task: "CAPABILITY JOURNEY: this must never be delivered",
                backend: "captured",
                workspace: .granted(path: workspace.path))
        } catch {
            thrown = error
        }

        let failure = try #require(thrown, "the dispatch succeeded, so the impostor is the worker")
        #expect(failure.kind == "fault",
                "an invariant cowork failed to keep is cowork's fault, not the caller's request")
        if case .refused = failure {
            Issue.record("a broken invariant reported as the caller's mistake: \(failure.message)")
        }
        #expect(!FileManager.default.fileExists(atPath: sentinel.path),
                "the file the workspace planted was executed")
    }

    @Test func `leaves the record ended rather than launching`() async throws {
        let records = try FileSystemDispatchRecords(root: recordsRoot)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-relative-image"))

        _ = try? await dispatcher(registry).dispatch(
            task: "CAPABILITY JOURNEY: this must never be delivered",
            backend: "captured",
            workspace: .granted(path: workspace.path))

        let identifiers = try records.identifiers()
        let id = try #require(identifiers.first,
                              "no record at all — the ending has nowhere to be read from")
        let stored = try records.record(id)
        let record = try #require(stored)
        #expect(record.state != .launching,
                "a record waiting for a worker that was never started never finishes")
        #expect(record.state != .succeeded,
                "nothing ran, so nothing succeeded")
        #expect(record.state.isTerminal, "the dispatch has to END, and it ended: \(record.state)")
        #expect(record.verdict?.state != .succeeded)
    }
}
//: @use-case:end dispatch.launch.a_refused_launch_ends_the_dispatch_rather_than_the_server

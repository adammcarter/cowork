@testable import CoworkKit
import Foundation
import Testing

/// What a launch is allowed to rest on.
///
/// This reverses a decision made on 2026-08-04 and it is worth saying why,
/// because the earlier reasoning was not silly. It went: the record is renamed
/// into place, so every reader already sees `launching`; refusing now would
/// strand a visible state with nothing running behind it and nobody coming to
/// settle it. That is an argument about VISIBILITY, and it is sound as far as
/// it goes.
///
/// The frame it missed is IRREVERSIBILITY. Authorising a launch is not merely
/// making a state visible — for an argv backend the spawn IS the disclosure of
/// the task, and no later kill takes it back. A record whose flush FAILED is a
/// record the disk has already said it could not keep, and disclosing a task on
/// the strength of one means the most irreversible act cowork performs rests on
/// the weakest evidence it holds.
///
/// So: a visible ending may still command a kill — killing is recoverable, and
/// leaving a worker alive against a visible ending is worse. A visible
/// AUTHORISATION may not disclose a task. The two are not the same act and the
/// old code treated them as one.
//: @use-case:dispatch.durability.a_task_is_never_disclosed_on_a_record_the_disk_refused_to_keep
@Suite
struct DurableBeforeDisclosureTests {
    private let root: URL
    private let id = DispatchID(value: "d_DURABLE")

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("durable-\(UUID().uuidString)")
    }

    private func registry(flushingDirectory: FlushOutcome) throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root,
                                                        flushingDirectory: flushingDirectory),
                 owner: Epoch(value: "epoch-durable"))
    }

    private func admitted(_ registry: Registry) async throws {
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
    }

    // MARK: The launch

    @Test func `a launch whose record could not be flushed is not authorised`() async throws {
        // The reversal. Nothing is spawned, so nothing is disclosed, so there is
        // nothing that cannot be taken back.
        let registry = try registry(flushingDirectory: .failing)
        try await admitted(registry)

        let authorisation = await registry.authorizeLaunch(id)

        guard case .persistenceFault = authorisation else {
            Issue.record("a task was authorised for disclosure on a record the disk refused: \(authorisation)")
            return
        }
    }

    @Test func `a launch whose record IS flushed proceeds, and says it is committed`() async throws {
        // The other half, or the test above passes by refusing everything.
        let registry = try registry(flushingDirectory: .succeeding)
        try await admitted(registry)

        guard case let .proceed(_, durability) = await registry.authorizeLaunch(id) else {
            Issue.record("an ordinary launch was refused"); return
        }
        #expect(durability == .committed, "and there is no `uncertain` left on this path")
    }

    // MARK: The ending, which is a different act

    @Test func `an ending that is visible but unflushed still commands a kill`() async throws {
        // Unchanged, deliberately, and the contrast is the point. Every reader
        // can see `cancelled`, so the worker must die or the visible state is a
        // lie — and a kill is recoverable in a way disclosure is not. What is
        // uncertain travels with the answer instead of deciding it
        // (ADR 018 clause 17).
        let registry = try registry(flushingDirectory: .failing)
        try await admitted(registry)
        _ = try await registry.handedOver(id)

        let outcome = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        guard case let .won(_, durability) = outcome else {
            Issue.record("a visible ending did not authorise termination: \(outcome)"); return
        }
        #expect(durability == .uncertain, "won, and honest about what nobody can vouch for")
    }

    // MARK: What the flush actually promises

    @Test func `a store that cannot promise the device says so rather than succeeding`() async throws {
        // `fsync` returns once the operating system has the bytes, not once the
        // drive does — so a store built on it and describing itself as surviving
        // a power cut is describing something it did not do. The stronger
        // primitive is not available on every filesystem, and one that cannot
        // offer it must REPORT that rather than quietly fall back to the weaker
        // one and keep the stronger word.
        let registry = try registry(flushingDirectory: .unsupported)
        try await admitted(registry)

        let authorisation = await registry.authorizeLaunch(id)

        guard case .persistenceFault = authorisation else {
            Issue.record("a launch was authorised on a flush nothing can vouch for: \(authorisation)")
            return
        }
    }
}
//: @use-case:end dispatch.durability.a_task_is_never_disclosed_on_a_record_the_disk_refused_to_keep

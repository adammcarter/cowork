@testable import CoworkKit
import Foundation
import Testing

/// Whether what a caller is told matches what the record holds.
///
/// `Status` is the only way anyone outside cowork learns anything, and it was
/// answering two of its questions from a guess rather than from the record.
/// Containment was the literal `unchecked` in every state — so the `fault` that
/// means a worker MAY HAVE SURVIVED could not reach a caller at all, and the
/// launch-window fix that made `fault` reachable stopped at the store. Output
/// settlement was read off `output == nil`, so an ending settled with no
/// transcript to give — an owner-lost dispatch, every time — was reported as
/// one whose transcript is still arriving. It never arrives, and a caller
/// polling for it waits for ever.
///
/// Both are the same mistake: a field carried, persisted, and then answered
/// around.
//: @use-case:dispatch.observe.status_reports_what_was_recorded
@Suite
struct StatusTruthTests {
    private let root: URL
    private let id = DispatchID(value: "d_STATUS")

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("status-\(UUID().uuidString)")
    }

    private func store(flushingDirectory: FlushOutcome = .succeeding) throws
        -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: root, flushingDirectory: flushingDirectory)
    }

    private func running(_ records: FileSystemDispatchRecords) throws {
        _ = try records.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try records.start(id)
    }

    private func read(_ records: FileSystemDispatchRecords) throws -> DispatchStatus {
        try Status(records: records).of(id)
    }

    // MARK: Containment

    @Test(arguments: [Containment.unchecked, .clean, .fault])
    func `containment is reported as the record holds it`(_ held: Containment) async throws {
        // Parameterised because the defect was a CONSTANT: any single case
        // could be satisfied by hard-coding that one instead. `fault` is the
        // case that matters — it is the only value meaning something may still
        // be running — but a test that only checked `fault` could be passed by
        // a different constant. `clean` joined when the verifier's vocabulary
        // did: record to status, case for case, the new word included.
        let records = try store()
        try running(records)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-status"))
        _ = await registry.claim(id, callerCancelled)
        await registry.settleEvidence(id, output: nil, containment: held, sawEOF: .yes)

        #expect(try read(records).containment.rawValue == held.rawValue)
    }

    @Test func `a dispatch nobody has finished with says its containment is pending`() throws {
        // `pending` and `unchecked` are different facts and a caller acts on
        // them differently: one says the question is still open, the other says
        // it was closed without being asked. Reporting a live dispatch as
        // `unchecked` claims a conclusion nothing has reached.
        let records = try store()
        try running(records)

        #expect(try read(records).containment.rawValue == Containment.pending.rawValue)
    }

    // MARK: Output settlement

    @Test func `an ending settled with nothing to give does not promise a transcript`() async throws {
        // The live defect. An owner-lost dispatch is reconciled with no output,
        // so `settlement` is complete while `output` stays nil — and a status
        // derived from `output == nil` tells every caller the transcript is
        // still coming. Nothing is coming. A polling client waits for ever.
        let records = try store()
        try running(records)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-status"))
        _ = await registry.claim(id, callerCancelled)
        await registry.settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .unknown)

        let status = try read(records)
        #expect(status.output == nil, "there genuinely is nothing to give")
        #expect(status.outputSettlement != .pending,
                "but that is a finished answer, not a promise of one")
    }

    @Test func `a settlement that could not be written is a fault, not a pending`() async throws {
        // Collapsing this into `pending` hides a failure behind a word that
        // means "wait" — which is the one thing a caller must not do here.
        let records = try store()
        try running(records)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-status"))
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))
        await registry.recordSettlementFault(id, because: "the disk went away")

        #expect(try read(records).outputSettlement == .fault)
    }

    @Test func `a settlement nobody can vouch for says so rather than claiming complete`() async throws {
        // ADR 018 clause 17: durability and settlement are separate visible
        // facts. The evidence is installed and every reader can see it; what is
        // unknown is whether it survived the flush. Reported as `complete` that
        // uncertainty is silently vouched for, and as `fault` an answer that is
        // probably fine is thrown away.
        let records = try store(flushingDirectory: .failing)
        try running(records)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-status"))
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))
        await registry.settleEvidence(
            id, output: RetainedOutput(standardOutput: Transcript(text: "said something")),
            containment: .unchecked, sawEOF: .yes)

        let status = try read(records)
        #expect(status.outputSettlement != .complete, "nothing here can vouch for that")
        #expect(status.outputSettlement != .fault, "and the answer is not lost either")
    }

    // MARK: What the caller actually reads

    @Test func `the rendered lines carry the record's own words`() async throws {
        // Through `rendered`, because that is the surface a caller sees. A
        // struct field corrected behind a renderer that still prints a constant
        // would be a fix nobody receives.
        let records = try store()
        try running(records)
        let registry = Registry(records: records, owner: Epoch(value: "epoch-status"))
        _ = await registry.claim(id, callerCancelled)
        await registry.settleEvidence(id, output: nil, containment: .fault, sawEOF: .unknown)

        let rendered = try read(records).rendered

        #expect(rendered.contains("containment: fault"),
                "a worker that may have survived, said out loud")
        #expect(!rendered.contains("output: pending"),
                "and not a transcript that is never coming")
    }
}
//: @use-case:end dispatch.observe.status_reports_what_was_recorded

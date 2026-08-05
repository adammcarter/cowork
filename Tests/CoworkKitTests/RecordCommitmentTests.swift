@testable import CoworkKit
import Foundation
import Testing

/// What the store can honestly say it knows.
///
/// Two facts live here that the build gets wrong today. A record cannot attest
/// to the durability of its own installation — its bytes are chosen before the
/// directory flush has happened — so commitment is attested from outside it. And
/// a cancelled worker has usually said something before it was stopped, which
/// arrives after the ending has already been committed.
//: @use-case:dispatch.durability.commitment_is_attested_from_outside_the_record
@Suite
struct RecordCommitmentTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("commitment-\(UUID().uuidString)")
    }

    private func store(flushingDirectory: FlushOutcome = .succeeding) throws -> FileSystemDispatchRecords {
        try FileSystemDispatchRecords(root: root, flushingDirectory: flushingDirectory)
    }

    private func seeded(_ store: FileSystemDispatchRecords,
                        _ id: DispatchID = DispatchID(value: "d_SEED")) throws -> DispatchID {
        _ = try store.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try store.start(id)
        return id
    }

    // MARK: Commitment is attested from outside the record

    @Test func `a flush that fails leaves no commitment behind`() throws {
        // The contradiction this closes: the record's bytes are chosen BEFORE
        // the directory flush is attempted, so a `persistence` field inside
        // them cannot describe the flush's outcome. Encoding "committed" lies
        // when the flush fails; encoding "uncertain" lies when it succeeds.
        //
        // So the marker is written afterwards, and its ABSENCE is what means
        // uncertain. Every error then points at false uncertainty and never at
        // a false claim of commitment — the only direction it may point.
        let writing = try store(flushingDirectory: .failing)
        let id = try seeded(writing)

        let outcome = try writing.settle(id, as: callerCancelled,
                                         with: nil)

        guard case .installedButNotFlushed = outcome else {
            Issue.record("a failed directory flush was reported as \(outcome)"); return
        }
        // Reopened, because what matters is what a DIFFERENT reader concludes —
        // a fresh process, or another cowork server sharing this root.
        let reader = try FileSystemDispatchRecords(root: root)
        #expect(try reader.record(id)?.state == .cancelled, "the ending is visible; that is why it must be true")
        #expect(reader.persistence(of: id) == .uncertain,
                "and visible is not the same as proven durable")
    }

    @Test func `a flush that succeeds is provable by a later reader`() throws {
        let writing = try store()
        let id = try seeded(writing)

        _ = try writing.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly), with: nil)

        let reader = try FileSystemDispatchRecords(root: root)
        #expect(reader.persistence(of: id) == .committed)
    }

    @Test func `a marker for another generation does not vouch for this one`() throws {
        // The wrong implementation this catches: a marker keyed only by
        // dispatch id. The first ending's marker would then vouch for every
        // later write to the same record, including one whose flush failed.
        let writing = try store()
        let id = try seeded(writing)
        _ = try writing.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly), with: nil)

        let failing = try FileSystemDispatchRecords(root: root, flushingDirectory: .failing)
        _ = try failing.settleEvidence(id, expecting: Generation(value: 3),
                                       output: nil, containment: .unchecked, sawEOF: .unknown)

        #expect(try FileSystemDispatchRecords(root: root).persistence(of: id) == .uncertain,
                "an older generation's marker must not certify a newer write")
    }

    // MARK: Evidence arrives after the ending

    @Test func `a cancelled record still receives the answer it had started`() throws {
        let writing = try store()
        let id = try seeded(writing)

        // Cancel commits with nothing retained: the guardian is still draining.
        let ending = try writing.settle(id, as: callerCancelled,
                                        with: nil)
        guard case let .committed(generation) = ending else {
            Issue.record("the ending was not committed"); return
        }

        _ = try writing.settleEvidence(
            id, expecting: generation,
            output: RetainedOutput(standardOutput: Transcript(text: "half an answer")),
            containment: .unchecked, sawEOF: .no)

        let reopened = try FileSystemDispatchRecords(root: root).record(id)
        #expect(reopened?.output?.standardOutput.text == "half an answer")
        #expect(reopened?.containment == .unchecked)
        #expect(reopened?.sawEOF == .no)
        #expect(reopened?.settlement == .complete)
    }

    @Test func `settling evidence cannot rewrite the ending that won`() throws {
        // The wrong implementation this catches: `settleEvidence` rebuilding the
        // record from its own snapshot. State alone surviving is not enough —
        // the diagnostics and the strength are the evidence a caller reads.
        let writing = try store()
        let id = try seeded(writing)
        // Its own verdict rather than the shared one, because the unusual pair
        // IS the fixture: what this test proves is that the diagnostics and the
        // strength survive a settlement. The cause travels beside them for the
        // same reason — it is part of the ending a later reader must be able to
        // rebuild, and a record that lost it would not decode at all.
        let verdict = Verdict(state: .cancelled,
                              diagnostics: ["cancelled.requested", "signal=9"],
                              strength: .declared,
                              cause: .cancelled(.callerRequested))
        guard case let .committed(generation) = try writing.settle(id, as: verdict, with: nil) else {
            Issue.record("not committed"); return
        }

        _ = try writing.settleEvidence(id, expecting: generation, output: nil,
                                       containment: .unchecked, sawEOF: .unknown)

        let after = try FileSystemDispatchRecords(root: root).record(id)?.verdict
        #expect(after?.state == .cancelled)
        #expect(after?.diagnostics == ["cancelled.requested", "signal=9"], "diagnostics are evidence")
        #expect(after?.strength == .declared, "and so is how much the verdict is worth")
    }

    @Test func `a stale generation cannot overwrite newer evidence`() throws {
        // Without the check, a guardian holding a pre-cancel snapshot could
        // clobber the settlement a later claimant already wrote.
        let writing = try store()
        let id = try seeded(writing)
        guard case let .committed(generation) = try writing.settle(
            id, as: callerCancelled, with: nil) else {
            Issue.record("not committed"); return
        }
        _ = try writing.settleEvidence(
            id, expecting: generation,
            output: RetainedOutput(standardOutput: Transcript(text: "the real answer")),
            containment: .unchecked, sawEOF: .yes)

        let refused = try writing.settleEvidence(
            id, expecting: generation,     // stale now: the settlement above moved it on
            output: RetainedOutput(standardOutput: Transcript(text: "a stale snapshot")),
            containment: .pending, sawEOF: .unknown)

        guard case .notCommitted = refused else {
            Issue.record("a stale generation was accepted: \(refused)"); return
        }
        let kept = try FileSystemDispatchRecords(root: root).record(id)
        #expect(kept?.output?.standardOutput.text == "the real answer", "the bytes on disk are unchanged")
        #expect(kept?.sawEOF == .yes)
    }

    // MARK: What a worker's stream did, said honestly

    @Test(arguments: [SawEOF.yes, .no, .unknown])
    func `whether the stream ended is remembered, including not knowing`(observed: SawEOF) throws {
        // `unknown` is the one that matters. A record written before this build
        // has no answer, and defaulting it to `no` would claim cowork observed
        // an unfinished stream when it observed nothing at all.
        let writing = try store()
        let id = try seeded(writing, DispatchID(value: "d_EOF_\(observed.rawValue)"))
        guard case let .committed(generation) = try writing.settle(
            id, as: Verdict(state: .succeeded, strength: .exitCodeOnly), with: nil) else {
            Issue.record("not committed"); return
        }

        _ = try writing.settleEvidence(id, expecting: generation, output: nil,
                                       containment: .unchecked, sawEOF: observed)

        #expect(try FileSystemDispatchRecords(root: root).record(id)?.sawEOF == observed)
    }
}
//: @use-case:end dispatch.durability.commitment_is_attested_from_outside_the_record

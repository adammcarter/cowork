@testable import CoworkKit
import Foundation
import Testing

/// The one place an ending is decided.
///
/// A guardian reports "the worker exited 3". What that MEANS is not its to say,
/// and keeping the two apart is what stops an exit cowork itself caused being
/// published as the worker's own failure (ADR 029 clause 5).
///
/// Nothing here is wired into the running product. The registry is built and
/// raced first, and switched on afterwards.
//: @use-case:dispatch.lifecycle.the_first_ending_is_the_ending
@Suite
struct RegistryClaimTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("registry-\(UUID().uuidString)")
    }

    private func registry(flushingDirectory: FlushOutcome = .succeeding) throws -> Registry {
        Registry(records: try FileSystemDispatchRecords(root: root,
                                                        flushingDirectory: flushingDirectory),
                 owner: Epoch(value: "epoch-ours"))
    }

    private func live(_ registry: Registry,
                      _ id: DispatchID = DispatchID(value: "d_CLAIM")) async throws -> DispatchID {
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        _ = try await registry.handedOver(id)
        return id
    }

    // MARK: One ending, however many claimants

    @Test func `the first ending wins and the second is told which`() async throws {
        let registry = try registry()
        let id = try await live(registry)

        let first = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))
        let second = await registry.claim(id, Verdict(state: .failed, strength: .exitCodeOnly))

        guard case .won = first else { Issue.record("the first claim did not win"); return }
        // Not merely "it lost" — the loser learns what stood, because a
        // guardian that reported an exit needs to know the ending was
        // cancellation rather than assume its own claim vanished.
        #expect(second == .lost(terminal: .cancelled))
    }

    @Test func `an illegal transition is refused, not reported as a lost race`() async throws {
        // These are different facts and the caller responds differently. Losing
        // a race means somebody else got there first; an illegal transition
        // means the claim was never possible. Collapsing them would also let
        // `lost` carry a NON-terminal state, which contradicts what it means.
        let registry = try registry()
        let id = DispatchID(value: "d_ILLEGAL")
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))

        // Queued: nothing was ever handed a task, so nothing can have succeeded.
        let outcome = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))

        guard case .refused = outcome else {
            Issue.record("an impossible ending was reported as \(outcome)"); return
        }
    }

    @Test func `a claim that could not be written authorises nothing`() async throws {
        // The inverse of the lie the ordering prevents: killing a worker on the
        // strength of an ending that never reached the disk. A caller reading
        // status afterwards would see the pre-cancel state for work already
        // dead.
        let registry = Registry(records: RefusingStore(), owner: Epoch(value: "epoch-ours"))

        let outcome = await registry.claim(DispatchID(value: "d_X"),
                                           Verdict(state: .cancelled, strength: .exitCodeOnly))

        guard case .persistenceFault = outcome else {
            Issue.record("a failed write was reported as \(outcome)"); return
        }
    }

    @Test func `an ending that is visible but unflushed still authorises termination`() async throws {
        // The record is renamed into place, so every reader sees `cancelled`
        // and will act on it — the worker must therefore die, or the visible
        // state is a lie. What is uncertain is only whether the ending survives
        // a power cut, and that is carried rather than allowed to decide
        // (ADR 018 clause 17).
        let registry = try registry(flushingDirectory: .failing)
        let id = try await live(registry)

        let outcome = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        guard case let .won(_, durability) = outcome else {
            Issue.record("a visible ending did not authorise termination: \(outcome)"); return
        }
        #expect(durability == .uncertain, "and the uncertainty travels with it")
    }

    // MARK: Waiting for a dispatch to be finished with

    @Test func `wait returns once the evidence has settled, not when the ending won`() async throws {
        // Resuming on the claim hands back `cancelled` with no transcript and
        // containment still pending — after which the same record materially
        // changes. A caller who understands `wait` as "collect the result" would
        // have been given something incomplete that looked final.
        let registry = try registry()
        let id = try await live(registry)

        async let waited = registry.wait(id, for: .seconds(5))
        try await Task.sleep(for: .milliseconds(50))
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))
        // Still draining at this point; the transcript arrives afterwards.
        try await Task.sleep(for: .milliseconds(50))
        await registry.settleEvidence(
            id, output: RetainedOutput(standardOutput: Transcript(text: "half an answer")),
            containment: .unchecked, sawEOF: .no)

        let record = try #require(await waited)
        #expect(record.state == .cancelled)
        #expect(record.output?.standardOutput.text == "half an answer",
                "the answer is there, which is the whole reason to wait rather than poll")
        #expect(record.settlement != .pending)
    }

    @Test func `a settlement that cannot be written still releases the waiter`() async throws {
        // Otherwise a dispatch whose evidence could not be persisted holds every
        // waiter forever. A fault is an answer; silence is not.
        let registry = try registry()
        let id = try await live(registry)
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        async let waited = registry.wait(id, for: .seconds(5))
        try await Task.sleep(for: .milliseconds(50))
        await registry.recordSettlementFault(id, because: "the disk went away")

        let record = try #require(await waited)
        #expect(record.settlement == .persistenceFault)
    }

    @Test func `a dispatch that settles before the wait is registered is not missed`() async throws {
        // The lost wakeup: read the record, find it live, then register — and
        // the settlement that happened in between is never seen, so the call
        // waits out its whole timeout on work that finished. Registration has
        // to happen in the same turn that read.
        let registry = try registry()
        let id = try await live(registry)
        _ = await registry.claim(id, Verdict(state: .succeeded, strength: .exitCodeOnly))
        await registry.settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .yes)

        let started = ContinuousClock.now
        let record = try #require(await registry.wait(id, for: .seconds(5)))

        #expect(record.state == .succeeded)
        #expect(ContinuousClock.now - started < .seconds(1), "already settled; there was nothing to wait for")
    }

    @Test func `a wait that expires reports the live state and cancels nothing`() async throws {
        // ADR 019 clause 7: `wait` bounds how long the CALL blocks, never the
        // dispatch. A caller giving up must not stop the work.
        let registry = try registry()
        let id = try await live(registry)

        let record = await registry.wait(id, for: .milliseconds(200))

        #expect(record?.state == .running, "what it is right now, not an invented ending")
        #expect(try await registry.record(id)?.state == .running, "and it is still going")
    }

    // MARK: One settlement, for the same reason there is one ending

    @Test func `the evidence for an ending is written once`() async throws {
        // The companion to the rule above, and it was held by convention rather
        // than by anything. `settleEvidence` re-reads the generation every time,
        // so a second call always matches and always installs — a later path
        // arriving with nothing to say would replace a real transcript with
        // `nil` and a real containment with `unchecked`, and the waiters the
        // first settlement released would have gone before it happened.
        //
        // Two paths can reach one ending: whoever won the claim, and a launch
        // learning of that ending at registration. Which of them arrives second
        // is a matter of scheduling, so the answer cannot depend on it.
        let registry = try registry()
        let id = try await live(registry)
        _ = await registry.claim(id, Verdict(state: .cancelled, strength: .exitCodeOnly))

        await registry.settleEvidence(
            id, output: RetainedOutput(standardOutput: Transcript(text: "what it said")),
            containment: .fault, sawEOF: .yes)
        await registry.settleEvidence(id, output: nil, containment: .unchecked, sawEOF: .unknown)

        let record = try #require(await registry.record(id))
        #expect(record.output?.standardOutput == Transcript(text: "what it said"))
        #expect(record.containment == .fault,
                "a worker that may have survived does not become one nobody looked at")
        #expect(record.sawEOF == .yes)
    }
}
//: @use-case:end dispatch.lifecycle.the_first_ending_is_the_ending

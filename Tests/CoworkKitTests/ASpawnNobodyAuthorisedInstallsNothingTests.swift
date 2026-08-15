@testable import CoworkKit
import Foundation
import Testing

/// Registering a spawn requires an authorisation that actually happened.
///
/// **Written because a mutation survived.** `InMemoryDispatchRecords.spawned`
/// had its `state == .launching` precondition removed and all 2,903 tests
/// stayed green — so a record sitting at `queued`, which by definition means
/// **no worker holds task content**, could be moved straight to `running` by a
/// registration nobody authorised.
///
/// The handshake exists to keep those two facts in step:
///
/// ```
///   queued      nobody holds the task
///   launching   a launch was authorised; the disclosure may be in flight
///   running     a spawn was registered against that authorisation
/// ```
///
/// Skipping the middle state is not a tidy shortcut. It is the record claiming
/// a worker was authorised when nothing authorised one, and every later reader
/// — status, list, ownership reconciliation — takes that claim at face value.
///
/// **Why nothing caught it.** `LaunchHandshakeTests` proves this rule
/// thoroughly, and proves it against `FileSystemDispatchRecords`. The
/// in-memory store implements the same handshake SEPARATELY, and nothing asked
/// it the same question. Two implementations of one rule, one of them tested —
/// which is the same shape as every other survivor in this sweep: the test
/// looks one step to the side of where this particular copy of the rule lives.
@Suite
struct ASpawnNobodyAuthorisedInstallsNothingTests {
    private let records = InMemoryDispatchRecords()

    private func queued(_ value: String = "d_UNAUTHORISED") throws -> DispatchID {
        let id = DispatchID(value: value)
        try records.write(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        return id
    }

    @Test func `a queued record cannot be told a spawn happened`() throws {
        let id = try queued()
        let answer = try records.spawned(id)

        guard case let .notCommitted(because) = answer else {
            Issue.record("""
            a registration was accepted against a record that authorised no launch, so the \
            store now says a worker is running that nothing ever permitted: \(answer)
            """)
            return
        }
        #expect(because.contains("queued"), "and it names the state it actually found: \(because)")
        #expect(try records.record(id)?.state == .queued,
                "the record is untouched — nothing was installed, as the answer said")
    }

    @Test func `the same record accepts the spawn once a launch is authorised`() throws {
        // The positive case, so the guard above cannot be satisfied by a
        // `spawned` that refuses everything.
        let id = try queued("d_AUTHORISED")
        _ = try records.launching(id)

        guard case .committed = try records.spawned(id) else {
            Issue.record("a spawn that WAS authorised should install"); return
        }
        #expect(try records.record(id)?.state == .running,
                "and the record moves to running, which is what the handshake is for")
    }

    @Test func `a settled record is refused rather than reopened`() throws {
        // The third state, and a different answer: terminal is a THROW, not a
        // `notCommitted`, because a spawn arriving after an ending is a
        // guardian that must contain rather than a store that installed
        // nothing.
        let id = try queued("d_ALREADY_ENDED")
        _ = try records.start(id)   // a record only ends from a live state
        _ = try records.settle(id, as: Verdict(state: .succeeded, strength: .exitCodeOnly))

        #expect(throws: DispatchRecordRefusal.self) {
            _ = try self.records.spawned(id)
        }
    }
}

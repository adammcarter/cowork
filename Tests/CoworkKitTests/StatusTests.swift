@testable import CoworkKit
import Foundation
import Testing

/// Reading a dispatch back.
///
/// ADR 016 clause 2 gives `status(id) -> record`. ADR 001 clause 7 decides the
/// harder half: what it says about the things cowork has not looked at.
/// Containment nobody established is reported as the record left it; output
/// that has not settled is `pending`, not complete. Absent evidence is never
/// filled in with success.
@Suite
struct StatusTests {
    private let records = InMemoryDispatchRecords()
    private let status: Status

    init() {
        status = Status(records: records)
    }

    /// Written AND handed over — see the note in DispatchRecordsTests.
    private func running(
        backend: String = "helper",
        workspace: ResolvedWorkspace? = nil
    ) throws -> DispatchID {
        let id = try write(backend: backend, workspace: workspace)
        try records.start(id)
        return id
    }

    private func write(
        backend: String = "helper",
        workspace: ResolvedWorkspace? = nil
    ) throws -> DispatchID {
        let id = DispatchID()
        try records.write(DispatchRecord(id: id, backend: backend, task: "work",
                                         workspace: workspace))
        return id
    }

    private let succeeded = Verdict(state: .succeeded, strength: .exitCodeOnly)
    private let failed = Verdict(state: .failed, diagnostics: ["cli.exit", "exit=1"],
                                 strength: .exitCodeOnly)

    // MARK: Reading what is there

    @Test func `reports a running dispatch as running`() throws {
        let id = try write()
        try records.start(id)   // a worker has the task; this is the live state

        let reported = try status.of(id)

        #expect(reported.state == .running)
        #expect(reported.id == id, "the answer is about the dispatch that was asked about")
    }

    @Test func `reports the dispatch that was asked about, not another`() throws {
        let asked = try write(backend: "asked")
        _ = try write(backend: "other")

        let reported = try status.of(asked)

        #expect(reported.id == asked)
        #expect(reported.backend == "asked")
    }

    @Test func `reports a settled dispatch with its verdict`() throws {
        let id = try write()
        try records.settle(id, as: failed)

        let reported = try status.of(id)

        #expect(reported.state == .failed)
        #expect(reported.verdict == failed,
                "the diagnostics travel with the state — a failure that says nothing is useless")
    }

    @Test func `reports the workspace grant, or that it was unconfined`() throws {
        let grant = ResolvedWorkspace(path: "/canonical/granted",
                                      identity: FileIdentity(device: 1, inode: 2))
        let confined = try write(workspace: grant)
        let unconfined = try write()

        #expect(try status.of(confined).workspace == grant)
        #expect(try status.of(unconfined).workspace == nil,
                "unconfined is a recorded choice, reported as such")
    }

    @Test func `reports the backend the dispatch was sent to`() throws {
        let id = try write(backend: "opencode")

        #expect(try status.of(id).backend == "opencode")
    }

    // MARK: Refusing what is not — ADR 001 clause 7

    @Test func `refuses an identifier nobody issued, by name`() {
        let absent = DispatchID()

        let refusal = #expect(throws: Status.Refused.self) {
            try status.of(absent)
        }

        #expect(refusal == .noSuchDispatch(absent),
                "an identifier that names nothing is refused, never answered with an empty record")
    }

    @Test func `a record cowork cannot read is a fault, never an absent dispatch`() throws {
        let store = FailingRecords()
        let status = Status(records: store)

        #expect(throws: DispatchRecordFault.self) {
            try status.of(DispatchID())
        }
    }

    // MARK: Saying what it has not looked at — ADR 001 clauses 7 and 10

    @Test func `reports containment as the ending left it, never better`() throws {
        // An ending is not an answer about containment. This one commits with
        // no evidence phase behind it, so nothing has looked and the record
        // still says `pending` — and status says that rather than promoting it
        // to a conclusion. `clean` is not in the vocabulary at all now, which is
        // the same claim made where it cannot be forgotten.
        let id = try running()
        try records.settle(id, as: succeeded)

        #expect(try status.of(id).containment == .pending)
    }

    @Test func `reports output settlement as pending rather than complete`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        #expect(try status.of(id).outputSettlement == .pending,
                "a terminal dispatch does not mean its output has drained")
    }

    @Test func `says where its verdict came from`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        #expect(try status.of(id).verdict?.strength == .exitCodeOnly,
                "a caller reads the provenance rather than inferring confidence from prose")
    }

    // MARK: It only reads — ADR 016 clause 7

    @Test func `reading twice changes nothing`() throws {
        let id = try running()
        try records.settle(id, as: succeeded)

        let first = try status.of(id)
        let second = try status.of(id)

        #expect(first == second)
    }

    @Test func `reading a running dispatch does not end it`() throws {
        let id = try write()
        try records.start(id)

        _ = try status.of(id)

        #expect(try records.record(id)?.state == .running)
    }

    @Test func `reading asks the store to read, and to do nothing else`() throws {
        // Observing the outcome is not enough: an implementation that wrote
        // something idempotent before reading would leave the record looking
        // untouched. This counts the calls, so read-only is proven at the
        // boundary rather than inferred from the result.
        let counting = CountingRecords()
        let status = Status(records: counting)

        _ = try status.of(counting.known)

        #expect(counting.reads == 1)
        #expect(counting.writes == 0)
        #expect(counting.settles == 0)
    }
}

/// Counts what `Status` asks of a store. Read-only is a claim about the calls
/// made, so the calls are what this measures.
private final class CountingRecords: DispatchRecords, @unchecked Sendable {
    let known = DispatchID()
    private let lock = NSLock()
    private var readCount = 0
    private var writeCount = 0
    private var settleCount = 0

    var reads: Int { lock.withLock { readCount } }
    var writes: Int { lock.withLock { writeCount } }
    var settles: Int { lock.withLock { settleCount } }

    /// A placeholder: this double counts calls and stores nothing, so what it
    /// would have attested is not a question any test here asks.
    private let held = Durability.committed(Generation(value: 0))

    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability {
        lock.withLock { writeCount += 1 }
        return held
    }

    @discardableResult
    func start(_ id: DispatchID) throws -> Durability { held }

    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability {
        lock.withLock { settleCount += 1 }
        return held
    }

    func record(_ id: DispatchID) throws -> DispatchRecord? {
        lock.withLock { readCount += 1 }
        return DispatchRecord(id: known, backend: "helper", task: "work", workspace: nil)
    }
}

/// A store that cannot read anything back.
private struct FailingRecords: DispatchRecords {
    private var held: Durability { .committed(Generation(value: 0)) }

    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability { held }
    @discardableResult
    func start(_ id: DispatchID) throws -> Durability { held }
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict,
                with output: RetainedOutput?) throws -> Durability { held }
    func record(_ id: DispatchID) throws -> DispatchRecord? {
        throw DispatchRecordFault.cannotRead("the disk is telling lies")
    }
}

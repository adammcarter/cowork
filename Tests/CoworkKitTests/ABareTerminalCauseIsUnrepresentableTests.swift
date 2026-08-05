// `@testable` only to mint DispatchIDs, which is internal on purpose.
@testable import CoworkKit
import Foundation
import Testing

/// The finding the whole BUILDABLE verdict rests on, tested where it is
/// actually made.
///
/// Round 5 closed with one correction and it was structural: **a bare
/// `timed_out` or a bare `cancelled` record is INVALID.**
///
/// ```
///   state: timed_out                 state: cancelled
///   timeout-limit: turn              cancellation-cause: input_delivery_fault
///   timeout-phase: input_delivery
/// ```
///
/// The words were doing two jobs each. `timed_out` does not mean "the worker
/// computed too long" — it means one configured measured bound expired, and a
/// session that sat waiting for a person for an hour would read exactly like a
/// worker that wedged. `cancelled` has never meant only "somebody asked for
/// it"; owner loss and shutdown reach it too.
///
/// **The matrix says UNREPRESENTABLE, not unrendered, and that distinction is
/// why this is here rather than only in a journey.** Two journeys sample two
/// terminal paths and would both pass against a build that emits the cause
/// where those two look and omits it on the other four routes — including
/// recovery, which reads bytes nobody rendered. The store's decoder is the one
/// place every route converges: it already refuses a record whose state
/// contradicts its verdict, for exactly this reason — *"preferring one silently
/// would turn damage into a plausible lie"* — and a cause-carrying state with
/// no cause is the same kind of damage.
@Suite
struct ABareTerminalCauseIsUnrepresentableTests {
    private let root: URL
    private let store: FileSystemDispatchRecords

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("terminal-cause-\(UUID().uuidString)")
        store = try FileSystemDispatchRecords(root: root)
    }

    /// Put bytes where the store keeps a record, and hand back the identifier.
    ///
    /// Planted rather than settled, because the claim is about what a READER
    /// will accept: recovery, a second process and a later build all arrive
    /// through this door holding nothing but the file. Writing through the
    /// store instead would only prove today's writer agrees with itself.
    @discardableResult
    private func plant(_ fields: [String: Any]) throws -> DispatchID {
        let id = DispatchID()
        try store.write(DispatchRecord(id: id, backend: "helper", task: "work", workspace: nil))
        // Generation 1 because that is what `write` just installed and vouched
        // for; a mismatch would only downgrade the settlement, but a fixture
        // that quietly reads as unproven is one whose failures are about the
        // commitment marker rather than about the cause.
        var stored: [String: Any] = ["version": 3, "id": id.value, "generation": 1,
                                     "backend": "helper", "task": "work",
                                     "verdictStrength": "exit_code_only"]
        stored.merge(fields) { _, new in new }
        try JSONSerialization.data(withJSONObject: stored).write(
            to: root.appendingPathComponent(id.value).appendingPathComponent("record.json"))
        return id
    }

    // MARK: A timeout that does not say which bound

    @Test func `a timed out record with no measured bound is refused`() throws {
        let id = try plant(["state": "timed_out", "verdictState": "timed_out"])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test func `a timed out record naming its bound is read back whole`() throws {
        // The other half, and it is not decoration: a rule that refused every
        // timeout would pass the test above while making the state unreachable.
        let id = try plant(["state": "timed_out", "verdictState": "timed_out",
                            "timeoutLimit": "input_wait"])

        let read = try store.record(id)
        #expect(read?.state == .timedOut)
    }

    @Test(arguments: ["input_wait", "total"])
    func `a bound that has no phases is refused one`(limit: String) throws {
        // `timeout-phase` settles that input delivery is a PHASE of the
        // per-turn limit rather than a fourth deadline wearing the same name.
        // A phase on a bound that has none puts the distinction back.
        let id = try plant(["state": "timed_out", "verdictState": "timed_out",
                            "timeoutLimit": limit, "timeoutPhase": "input_delivery"])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test func `a per turn timeout that does not say which phase is refused`() throws {
        let id = try plant(["state": "timed_out", "verdictState": "timed_out",
                            "timeoutLimit": "turn"])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test(arguments: ["deadline", "turn_limit", "", "TURN"])
    func `a bound outside the closed vocabulary is refused`(limit: String) throws {
        // A closed vocabulary or it is not a cause: a free string would let a
        // later build write whatever it liked into the field the whole verdict
        // now rests on.
        let id = try plant(["state": "timed_out", "verdictState": "timed_out",
                            "timeoutLimit": limit])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    // MARK: A cancellation that does not say whose it was

    @Test func `a cancelled record with no cause is refused`() throws {
        let id = try plant(["state": "cancelled", "verdictState": "cancelled"])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    @Test(arguments: ["caller_requested", "owner_loss", "shutdown", "input_delivery_fault"])
    func `a cancellation naming a closed cause is read back whole`(cause: String) throws {
        let id = try plant(["state": "cancelled", "verdictState": "cancelled",
                            "cancellationCause": cause])

        let read = try store.record(id)
        #expect(read?.state == .cancelled)
    }

    @Test(arguments: ["because", "user", ""])
    func `a cancellation cause outside the closed set is refused`(cause: String) throws {
        let id = try plant(["state": "cancelled", "verdictState": "cancelled",
                            "cancellationCause": cause])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }

    // MARK: The rule is targeted, not blanket

    @Test(arguments: ["succeeded", "failed", "needs_input", "blocked"])
    func `a terminal state that carries no cause needs none`(state: String) throws {
        // The opposite mistake, and it is just as bad. Four of the six endings
        // say everything they mean in one word — a worker succeeded, or failed,
        // or declared it was stuck — and demanding a cause from them would make
        // every record this build has already written unreadable.
        let id = try plant(["state": state, "verdictState": state])

        let read = try store.record(id)
        #expect(read?.state.rawValue == state)
    }

    @Test func `a cause on a state that cannot have one is refused`() throws {
        // A `succeeded` record carrying a cancellation cause is not a richer
        // record; it is two claims that cannot both be true, and reading past
        // one of them is how damage becomes a plausible lie.
        let id = try plant(["state": "succeeded", "verdictState": "succeeded",
                            "cancellationCause": "caller_requested"])

        #expect(throws: DispatchRecordFault.self) {
            try store.record(id)
        }
    }
}

/// Where accepted dispatches are written down.
///
/// `write` returns only once the record is installed: the dispatcher publishes
/// an identifier on the strength of that, so a store that cannot install it
/// must throw rather than return (ADR 016 clause 10, ADR 021).
///
/// Every mutation answers with the `Durability` it achieved, because installed
/// and durable are different facts and the caller decides differently on each
/// (ADR 018 clause 17). A store that could only throw or succeed would force
/// every caller to treat a visible-but-unproven record as either a failure or a
/// promise, and it is neither.
///
/// `settle` is at-most-once. The first ending to commit is the dispatch's
/// ending; every later claim is refused with the ending that already stood,
/// never applied over it (ADR 018 clause 5).
public protocol DispatchRecords: Sendable {
    @discardableResult
    func write(_ record: DispatchRecord) throws -> Durability
    /// The task has been handed over: `queued` becomes `running`. Separate from
    /// `write` because the two mark different moments — one that a dispatch
    /// exists, one that a worker has it — and a crash between them is a
    /// different situation with a different safe response.
    @discardableResult
    func start(_ id: DispatchID) throws -> Durability
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict, with output: RetainedOutput?) throws -> Durability
    func record(_ id: DispatchID) throws -> DispatchRecord?
}

public extension DispatchRecords {
    /// Settling an ending with nothing retained — a dispatch that produced no
    /// output cowork could keep, or a caller that only cares about the ending.
    /// Kept so "there was no output" stays sayable without inventing an empty
    /// transcript that claims the worker said nothing.
    @discardableResult
    func settle(_ id: DispatchID, as verdict: Verdict) throws -> Durability {
        try settle(id, as: verdict, with: nil)
    }
}

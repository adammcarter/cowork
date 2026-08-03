/// Where accepted dispatches are written down.
///
/// `write` returns only once the record is durable: the dispatcher publishes an
/// identifier on the strength of that promise, so a store that cannot keep it
/// must throw rather than return (ADR 016 clause 10, ADR 021).
///
/// `settle` is at-most-once. The first ending to commit is the dispatch's
/// ending; every later claim is refused with the ending that already stood,
/// never applied over it (ADR 018 clause 5).
public protocol DispatchRecords: Sendable {
    func write(_ record: DispatchRecord) throws
    func settle(_ id: DispatchID, as verdict: Verdict) throws
    func record(_ id: DispatchID) throws -> DispatchRecord?
}

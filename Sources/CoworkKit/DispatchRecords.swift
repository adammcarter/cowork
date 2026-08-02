/// Where accepted dispatches are written down. `write` returns only once the
/// record is durable: the dispatcher publishes an identifier on the strength
/// of that promise, so a store that cannot keep it must throw rather than
/// return (ADR 016 clause 10, ADR 021).
public protocol DispatchRecords: Sendable {
    func write(_ record: DispatchRecord) throws
}

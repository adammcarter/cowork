/// What cowork will tell a caller about one dispatch (ADR 016 clause 2).
///
/// It reports what the record knows and, just as importantly, marks what
/// cowork has not looked at. ADR 001 clause 7: an unchecked containment is
/// `unchecked`, not `clean`; output that has not settled is `pending`, not
/// complete. Absent evidence is never filled in with success.
public struct DispatchStatus: Equatable, Sendable {
    public let id: DispatchID
    public let backend: String
    public let workspace: ResolvedWorkspace?
    public let state: DispatchState
    /// How it ended, with the strength of that judgement. `nil` while running.
    public let verdict: Verdict?
    public let containment: Containment
    public let outputSettlement: OutputSettlement

    /// Whether cowork established that the dispatch left nothing running.
    public enum Containment: String, Equatable, Sendable {
        /// Nobody looked. The honest default, and never to be read as `clean`.
        case unchecked
        case clean
        case fault
    }

    /// Whether everything the worker said has been captured and stored.
    public enum OutputSettlement: String, Equatable, Sendable {
        /// Not finished, or never started. A terminal dispatch does not imply
        /// its output has drained (ADR 018 clause 10).
        case pending
        case complete
        case fault
    }
}

/// Reading a dispatch back. Read-only by construction: it holds a store and
/// asks it questions, and has no way to change anything (ADR 016 clause 7).
public struct Status: Sendable {
    /// The caller named something that does not exist. Distinct from a fault,
    /// which is cowork failing to answer a fair question.
    public enum Refused: Error, Equatable, Sendable {
        case noSuchDispatch(DispatchID)
    }

    private let records: DispatchRecords

    public init(records: DispatchRecords) {
        self.records = records
    }

    public func of(_ id: DispatchID) throws -> DispatchStatus {
        guard let record = try records.record(id) else {
            throw Refused.noSuchDispatch(id)
        }
        return DispatchStatus(
            id: record.id,
            backend: record.backend,
            workspace: record.workspace,
            state: record.state,
            verdict: record.verdict,
            // Both are constants rather than fields on the record, because
            // nothing in this rewrite performs either check yet. Reporting a
            // stored value would imply an observation nobody made.
            containment: .unchecked,
            outputSettlement: .pending)
    }
}

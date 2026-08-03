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
    /// What the worker said. `nil` while it is still saying it.
    public let output: RetainedOutput?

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

public extension DispatchStatus {
    /// What a caller is told, as lines of `key: value`.
    ///
    /// Here rather than in the transport because it is a set of decisions —
    /// which facts appear, in what order, and how absence is spelt — and a
    /// decision made inside the MCP layer is one no test below the transport
    /// can reach.
    var rendered: String {
        var lines = ["id: \(id.value)",
                     "backend: \(backend)",
                     "state: \(state.rawValue)",
                     // Said, not omitted: an absent line reads as a workspace
                     // nobody recorded, and unconfined is a grant somebody made.
                     "workspace: \(workspace?.path ?? "unconfined")"]
        if let verdict {
            lines.append("verdict: \(verdict.state.rawValue) (\(verdict.strength.rawValue))")
            // One diagnostic per line: they are separate observations, and
            // joining them loses where one ends and the next begins.
            lines += verdict.diagnostics.map { "diagnostic: \($0)" }
        }
        // Also said out loud: "nobody looked" is not nothing (ADR 001 clause 7).
        lines.append("containment: \(containment.rawValue)")
        lines.append("output: \(outputSettlement.rawValue)")

        if let output {
            // Loss before content, so a reader cannot take the tail for the
            // whole answer without having been told (ADR 020 clause 5).
            if !output.isComplete {
                lines.append("output-dropped-bytes: "
                    + "\(output.standardOutput.droppedBytes + output.standardError.droppedBytes)")
            }
            if !output.standardOutput.isValidText || !output.standardError.isValidText {
                lines.append("output-not-text: characters were replaced to render this")
            }
            // Labelled and kept apart, because which channel said a thing is
            // part of what it means (ADR 020 clause 2).
            if !output.standardOutput.text.isEmpty {
                lines.append("--- stdout ---")
                lines.append(output.standardOutput.text)
            }
            if !output.standardError.text.isEmpty {
                lines.append("--- stderr ---")
                lines.append(output.standardError.text)
            }
        }
        return lines.joined(separator: "\n")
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

    /// Reading back an identifier a caller was given.
    ///
    /// Takes the string rather than a `DispatchID`, because minting one stays
    /// cowork's alone (ADR 016 clause 3) — a caller hands back what it was
    /// told, and a value naming nothing is refused rather than trusted.
    public func of(_ value: String) throws -> DispatchStatus {
        try of(DispatchID(value: value))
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
            // No longer a constant. Nothing performs a containment check yet,
            // so that one stays `unchecked` — but output is now kept, so this
            // is an answerable question and answering it honestly is the point.
            outputSettlement: record.output == nil ? .pending : .complete,
            output: record.output)
    }
}

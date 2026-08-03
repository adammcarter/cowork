/// What cowork durably knows about a dispatch. It exists before the identifier
/// is returned and before anything is spawned, so a crash in that window
/// leaves a record to reconcile rather than work nobody can account for
/// (ADR 021).
public struct DispatchRecord: Equatable, Sendable {
    public let id: DispatchID
    public let backend: String
    public let task: String
    /// `nil` is unconfined — recorded as a choice, never as an absence.
    public let workspace: ResolvedWorkspace?
    public private(set) var state: DispatchState
    /// How it ended, once it has. `nil` while it is still running.
    public private(set) var verdict: Verdict?
    /// What the worker said, once it has finished saying it. `nil` while
    /// running — which is not the same as having said nothing, and a caller
    /// polling a live dispatch has to be able to tell those apart.
    public private(set) var output: RetainedOutput?

    /// A record is born QUEUED: it exists, and nothing has the task yet
    /// (ADR 018 clause 1). There is no way to construct one that has already
    /// ended, because an ending is something a store commits rather than
    /// something a caller asserts — that is what makes "the first ending wins"
    /// a rule and not a convention.
    public init(id: DispatchID, backend: String, task: String, workspace: ResolvedWorkspace?) {
        self.id = id
        self.backend = backend
        self.task = task
        self.workspace = workspace
        // Queued, not running. The record exists; nothing has the task yet
        // (ADR 018 clause 1), and claiming otherwise would make the crash
        // window indistinguishable from a worker that was actually going.
        self.state = .queued
        self.verdict = nil
    }

    /// This record, now that something has been handed the task.
    ///
    /// One-way, and only from `queued`. A running dispatch that could be
    /// rewound would let a retry offer work a worker already has; a settled one
    /// that could be reopened would break the rule that the first ending wins.
    func started() -> DispatchRecord {
        guard state == .queued else { return self }
        var started = self
        started.state = .running
        return started
    }

    /// This record, ended. Used only by a store that has already established
    /// under its own lock that this is the ending that won.
    func settled(as verdict: Verdict, with output: RetainedOutput? = nil) -> DispatchRecord {
        var settled = self
        settled.state = verdict.state
        settled.verdict = verdict
        settled.output = output
        return settled
    }
}

/// What a worker said, kept.
///
/// Two channels, not one (ADR 020 clause 2): a worker's progress chatter on
/// stderr and its answer on stdout are different evidence, and flattening them
/// both makes the answer hard to find and invents an interleaving cowork never
/// observed.
public struct RetainedOutput: Equatable, Sendable, Codable {
    public let standardOutput: Transcript
    public let standardError: Transcript

    public init(standardOutput: Transcript, standardError: Transcript = Transcript(text: "")) {
        self.standardOutput = standardOutput
        self.standardError = standardError
    }

    /// Whether everything the worker said was kept. Independent of whether the
    /// work succeeded (ADR 020 clause 6) — cowork does not rewrite a verdict
    /// because it could not retain the whole answer.
    public var isComplete: Bool {
        standardOutput.isComplete && standardError.isComplete
    }
}

/// The caller asked for something that cannot be done, and nothing happened.
/// Distinct from a fault: a refusal is about the request (ADR 016 clause 4).
public enum DispatchRecordRefusal: Error, Equatable, Sendable {
    /// Asked to settle a dispatch nobody wrote down.
    case noSuchRecord(DispatchID)
    /// Asked to settle a dispatch that already ended. Carries the ending that
    /// stood, so the losing claimant learns what won rather than merely that it
    /// lost (ADR 018 clause 5).
    case alreadyTerminal(DispatchID, state: DispatchState)
    /// Asked to settle with a verdict that is not an ending. `running` settles
    /// nothing, and accepting it would leave the record open for a later claim
    /// while looking like it had been decided.
    case notAnEnding(DispatchState)
    /// Asked to end a dispatch in a way its current state cannot reach — a
    /// queued dispatch cannot have *succeeded*, because success means a worker
    /// ran and none did (ADR 018 clause 1).
    case illegalEnding(DispatchID, from: DispatchState, to: DispatchState)
    /// Asked to write a record under an identifier already in use. Identifiers
    /// are minted, never supplied, so this is cowork failing to keep them
    /// unique — and overwriting would erase an ending that had already won.
    case identifierAlreadyUsed(DispatchID)
}

/// Cowork could not do its own job. Never the caller's to correct, and never
/// returned as an acknowledgement (ADR 016 clause 10).
public enum DispatchRecordFault: Error, Equatable, Sendable {
    case cannotWrite(String)
    /// The record is there but cowork cannot make sense of it. Distinct from
    /// an absent record, because "this never happened" and "cowork cannot tell
    /// you what happened" are different answers and only one of them is true.
    case cannotRead(String)
}

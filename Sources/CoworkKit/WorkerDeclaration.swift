import Foundation

/// Why a worker stopped early, in its own words but not in prose.
///
/// A structured statement rather than a formatting convention, because a
/// convention the model must remember through a long run fails silently late —
/// in exactly the runs that most need it (ADR 026 clause 3).
public struct WorkerDeclaration: Equatable, Sendable, Codable {
    /// The two endings a worker may claim. Neither is ever inferred: absent a
    /// declaration a clean finish stays `succeeded` and a dirty one `failed`,
    /// and no natural-language marker is recognised (ADR 026 clause 2).
    public enum Stop: String, Equatable, Sendable, Codable {
        /// It needs a decision or a fact. Answerable by continuing the same
        /// context.
        case needsInput = "needs_input"
        /// It lacked access or a capability. Not answerable by continuing —
        /// what must change is the grant (ADR 026 clause 7).
        case blocked
    }

    public let stop: Stop
    public let reason: String
    /// Required for `needsInput`, meaningless for `blocked`. A `needs_input`
    /// with no question is a dead end wearing the name of a live one.
    public let question: String?
    /// The secret the supervisor minted for this dispatch alone.
    public let token: String
}

/// The one door into cowork from inside a worker, held open for exactly one
/// dispatch (ADR 026 clauses 3 and 4).
///
/// Cowork is otherwise unreachable from a worker on purpose: the child
/// environment is an allow-list and no MCP server is registered for it. The
/// shape of this door is the containment:
///
///   * the worker is handed a FILE PATH and a SECRET, never a dispatch
///     identifier — there is no identity for it to edit, so there is no sibling
///     dispatch it can declare for, which matters because role fan-out makes
///     siblings routine;
///   * the record store never travels, so a worker cannot read or rewrite any
///     other dispatch's record;
///   * the secret lives in cowork's memory. The directory is `0700`, but every
///     worker on this machine runs as the same user and the temporary directory
///     is listable — so file permissions alone would not stop a sibling writing
///     here. A declaration sealed with any other secret is refused by name.
public struct DeclarationChannel: Sendable, Equatable {
    public let directory: URL
    /// Minted per dispatch, held by cowork, handed only to its own worker.
    public let token: String

    /// Where the worker's statement lands. Inside the channel directory, so
    /// removing the channel removes the statement with it.
    public var file: URL { directory.appendingPathComponent("declaration.json") }

    /// Where a SESSION worker declares the result of each turn. Beside
    /// `declaration.json` in the same per-dispatch directory, so removing the
    /// channel removes the turn journal with it.
    ///
    /// It cannot reuse the declaration channel and that is not a preference:
    /// `declaration.json` is one statement per DISPATCH, and a session declares
    /// a result per TURN. Appending several statements to a file whose whole
    /// contract is "one whole statement, read once the worker has gone" would
    /// make a mid-run read unable to tell a finished statement from one being
    /// replaced.
    public var turnFile: URL { directory.appendingPathComponent("turns.jsonl") }

    /// Exactly what the worker is given, and nothing else.
    public var environment: [String: String] {
        ["COWORK_DECLARE_PATH": file.path, "COWORK_DECLARE_TOKEN": token]
    }

    /// The same, plus the turn channel — and ONLY for an interactive dispatch.
    ///
    /// The conditional is the whole of why this is a second property rather
    /// than a widened first one. `TheChildIsBornCleanJourney` pins the child
    /// environment to an exact list, and its comment says exactly why:
    /// *"nothing leaked" is satisfied by a build that quietly ADDS something
    /// nobody reviewed.* That test is right. A one-shot worker's set stays
    /// exactly what it was, and a conditional, declared, tested addition is not
    /// the quiet one that test exists to catch.
    public var sessionEnvironment: [String: String] {
        environment.merging(["COWORK_TURN_PATH": turnFile.path]) { _, new in new }
    }

    /// What cowork found in the channel when the dispatch ended.
    ///
    /// `Sendable` because it is read inside the guardian's actor and decided on
    /// inside the registry's. A result that could not cross that boundary would
    /// have to be re-read by whoever settles the record, and a second read is a
    /// second answer — taken after the run, from a door the dispatcher may
    /// already have shut behind it.
    public enum Read: Equatable, Sendable {
        case none
        case declared(WorkerDeclaration)
        /// A statement cowork cannot attribute or cannot use. A third case
        /// rather than a silent `none`, because dropping it would hide either a
        /// corrupt write or an attempt to speak for someone else — and would
        /// report a broken channel as a worker that simply did not use one
        /// (ADR 026 clause 9).
        case refused(String)
    }

    public init(directory: URL, token: String) {
        self.directory = directory
        self.token = token
    }

    /// One channel, for one dispatch, or none at all.
    ///
    /// `nil` when the directory cannot be made: the dispatch then runs with no
    /// declaration surface, which is visible rather than fatal — the variables
    /// are simply absent, and a worker that looks for them finds nothing rather
    /// than being handed a door that leads somewhere else (ADR 026 clause 6).
    public static func made() -> DeclarationChannel? {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cowork-declare-\(getpid())-\(UUID().uuidString)")
        guard (try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        // Enough that guessing is not a strategy. The mode keeps other accounts
        // out; this keeps a sibling of this user's own out.
        return DeclarationChannel(directory: directory, token: UUID().uuidString)
    }

    /// Remove the channel and the statement inside it. A declaration is
    /// evidence for exactly one run, and a leftover file is a statement waiting
    /// to be read as some later dispatch's.
    public func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    public func read() -> Read {
        guard FileManager.default.fileExists(atPath: file.path) else {
            // Most runs. Clause 2: absent a declaration the exit code decides,
            // and nothing about that is a fault.
            return .none
        }
        guard let bytes = try? Data(contentsOf: file) else {
            return .refused("declare.unreadable")
        }
        guard let declared = try? JSONDecoder().decode(WorkerDeclaration.self, from: bytes) else {
            // Never `.none`. Degrading here would report a broken channel as a
            // worker that simply did not use it — and the run whose channel
            // broke is exactly the run that needed it (clause 9).
            return .refused("declare.malformed")
        }
        // Compared before anything in the statement is believed. Every worker
        // on this machine runs as the same user and the temporary directory is
        // listable, so the directory mode does not keep a SIBLING out; the
        // secret is what makes this channel one dispatch wide.
        guard declared.token == token else {
            return .refused("declare.wrong-token")
        }
        guard !declared.reason.isEmpty else {
            return .refused("declare.missing-reason")
        }
        // A needs_input with nothing to answer is a dead end wearing the name of
        // a live one (clause 7).
        if declared.stop == .needsInput,
           declared.question?.isEmpty ?? true {
            return .refused("declare.question-required")
        }
        return .declared(declared)
    }
}

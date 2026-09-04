import Foundation

/// Whether a configured backend can actually WRITE A FILE — proved by running
/// a worker and reading the file back.
///
/// `capabilities` says a row is reachable and admitted. That is not the same
/// claim as "dispatching will produce work". Measured: a local CLI row can
/// exit 0 having written nothing while cowork reports success. This type is
/// the probe that closes that gap.
///
/// Four words, each a different claim:
///
/// ```
///   proven         a file at the path cowork named came back carrying the
///                  nonce cowork chose. basis: written_file.
///   not_proven     it ran, and no such file came back. basis: dispatch.
///                  NEVER upgraded to "cannot" or "absent" — one failure is
///                  not a verdict; the attempt lines say what was tried.
///   not_possible   an endpoint: one HTTP request, no process, no filesystem.
///                  basis: transport. Nothing is started.
///   not_attempted  the configuration rejected the row. basis:
///                  configuration_rejected. Nothing is run.
/// ```
///
/// Rendering matches `Capabilities` and `Catalogue`: `key: value` rows,
/// `RenderedField` bounds on free strings, blank line between rows, response
/// opens with `configuration-snapshot-revision:`. Attempt lines use the same
/// `word(detail)` form as `launch-preflight: not_performed(configuration_rejected)`.
///
/// ## Task contract (what the worker is told)
///
/// Each attempt dispatches a task whose body CONTAINS these two lines
/// (additional prose is fine; tests parse these keys):
///
/// ```
/// hands-file: <absolute path to the proof file>
/// hands-nonce: <nonce>
/// ```
///
/// The absolute path MUST lie inside the probe directory that was granted as
/// the dispatch workspace (`.granted(path:)`, NOT `.provisioned`). Proof is
/// CONTAINMENT, not equality: a regular file at that path whose bytes contain
/// the nonce counts, even if the writer appended a trailing newline.
///
/// ## Attempt grammar
///
/// `hands-attempt-<n>: <outcome>(<ending>)` with no space. Outcomes:
/// `proof`, `no_file`, `wrong_content`, `not_run`. `<ending>` is the dispatch's
/// terminal `DispatchState.rawValue`, or `not_run` when no worker started.
/// Endpoint and rejected rows render `hands-attempts: 0` and no attempt lines.
///
/// ## Probe directory
///
/// Cowork creates its OWN directory for the probe, chooses a fresh nonce and
/// filename per attempt, dispatches, waits, then judges the file. The directory
/// is removed on EVERY exit path, including a thrown error. Default attempt
/// bound is 2; stop at the first proof.
public struct Hands: Sendable {

    /// The caller asked about something that is not in the snapshot's
    /// vocabulary, and nothing was answered. Same shape as
    /// `Capabilities.Refused.unknownBackend`.
    public enum Refused: Error, Equatable, Sendable {
        case unknownBackend(named: String, configured: [String])
        /// Configured globally, hidden from this project by its profile
        /// selection. Named separately from `unknownBackend` because they have
        /// different fixes: one is a typo, the other is a decision somebody
        /// made about this project.
        case maskedBackend(named: String, visible: [String])
        /// The project's profile selection cannot be resolved, so nothing was
        /// probed — serving the whole snapshot would quietly widen reach.
        case unusableConfiguration(String)

        /// Refused BY NAME, so a caller can branch without reading English.
        public var message: String {
            switch self {
            case let .unknownBackend(named, configured):
                "unknownBackend: \(named) is not in this configuration snapshot. "
                    + "Configured: \(configured.joined(separator: ", "))"
            case let .maskedBackend(named, visible):
                "maskedBackend: \(named) is configured but not visible to this project. "
                    + "Visible: \(visible.joined(separator: ", "))"
            case let .unusableConfiguration(detail):
                "unusableConfiguration: \(detail)"
            }
        }
    }

    private enum Bound {
        static let backendBytes = 256
    }

    /// How long one attempt may wait for the worker to finish. Shell probes
    /// finish in milliseconds; this bound is only a ceiling so a stuck worker
    /// cannot hold the tool forever.
    private static let attemptWait: Duration = .seconds(60)

    private let configuration: Configuration
    private let dispatcher: Dispatcher
    private let registry: Registry
    private let maxAttempts: Int

    /// - Parameters:
    ///   - configuration: the snapshot the probe reports against.
    ///   - dispatcher: the seam that starts each attempt (`dispatch`).
    ///   - registry: the seam that waits for each attempt to end (`wait`).
    ///   - maxAttempts: bounded tries, default 2; stop at the first proof.
    public init(
        configuration: Configuration,
        dispatcher: Dispatcher,
        registry: Registry,
        maxAttempts: Int = 2
    ) {
        self.configuration = configuration
        self.dispatcher = dispatcher
        self.registry = registry
        self.maxAttempts = maxAttempts
    }

    /// WHAT `backend_prove` ANSWERS WITH, as data.
    ///
    /// `backend` is OPTIONAL because a configuration that names nothing answers
    /// with the revision alone — the same absence the text has, kept rather than
    /// filled in with an empty object.
    ///
    /// The attempts are a numbered FAMILY rather than an array, because that is
    /// what the wire calls them: `hands-attempt-1`, `hands-attempt-2`. A caller
    /// reads `hands-attempts` for how many there are.
    public static var schema: AnswerSchema {
        AnswerSchema([
            .init("configuration-snapshot-revision", .string, required: true),
            .init("backend", .object(AnswerSchema([
                .init("backend-display", .string, required: true),
                .init("backend-id", .string, required: true),
                .init("transport", .string, required: true),
                .init("hands", .string, required: true),
                .init("hands-basis", .string, required: true),
                .init("hands-attempts", .number, required: true),
            ], patterned: [.init("^hands-attempt-[0-9]+$", .string)]))),
        ])
    }

    /// Probe one named backend and render the answer.
    ///
    /// Accepts the same spelling `dispatch` accepts: bare row name, or
    /// `row/model` where the row is everything before the first slash and the
    /// model portion stays whole. Vocabulary, endpoint, and
    /// configuration-rejected checks use the row; dispatch and `backend-id`
    /// keep the full asked-for name.
    public func rendered(for name: String) async throws(Refused) -> String {
        try await answer(for: name).text
    }

    /// The same probe as the ONE VALUE both views come off.
    ///
    /// The row is a REGION and not a list, because there is at most one of it:
    /// a probe of one named backend answers about that backend, and a
    /// configuration that names nothing answers with the revision alone. An
    /// empty object standing in for the second would be cowork reporting a look
    /// it never made.
    public func answer(for name: String) async throws(Refused) -> Answer {
        // Profile filtering BEFORE the vocabulary check (ADR 011 clause 10).
        // Same funnel as `Dispatcher`; unrunnable keys are included because a
        // rejected row is still inside the maskable vocabulary. A masked name
        // must not be probed and must not come back as `not_proven`.
        let visible: Set<String>?
        let visibleModels: Set<String>?
        do {
            visible = try configuration.visibleCLIBackends()
            visibleModels = try configuration.visibleModels()
        } catch {
            throw .unusableConfiguration("\(error)")
        }
        let cli = Set(configuration.backends.keys.filter { visible?.contains($0) ?? true })
        let rejected = Set(configuration.unrunnableBackends.keys
            .filter { visible?.contains($0) ?? true })
        let offeredProviders = Set(configuration.providers.keys.filter { provider in
            guard let visibleModels else { return true }
            return visibleModels.contains { ModelBackend($0)?.provider == provider }
        })
        let configured = (Array(cli) + Array(rejected) + Array(offeredProviders)).sorted()

        // An explicit empty selection names nothing. `hands` never enumerates,
        // but a row here would be the same leak an extra identifier is on the
        // other two tools — so the answer carries no backend at all.
        if configured.isEmpty {
            let revision = Capabilities.snapshotRevision(of: configuration)
            return Answer([.field("configuration-snapshot-revision", .exact(revision))])
        }

        // Same split as dispatch (`ModelBackend`): first slash separates the
        // configured row from the model's own name (which may itself carry
        // slashes). No slash → the whole name is the row.
        let row = ModelBackend(name)?.provider ?? name

        if configured.contains(row) {
            // Visible — answer it.
        } else if configuration.backends[row] != nil
            || configuration.unrunnableBackends[row] != nil
            || configuration.providers[row] != nil {
            throw .maskedBackend(named: name, visible: configured)
        } else {
            throw .unknownBackend(named: name, configured: configured)
        }

        // Answer from the configuration alone. An endpoint is one HTTP request
        // with no process and no filesystem — nothing is started or contacted.
        if configuration.providers[row] != nil {
            return render(
                name: name,
                transport: "endpoint",
                hands: "not_possible",
                basis: "transport",
                attempts: [])
        }

        // The reader already rejected this row. Nothing is dispatched.
        if configuration.unrunnableBackends[row] != nil {
            return render(
                name: name,
                transport: "cli",
                hands: "not_attempted",
                basis: "configuration_rejected",
                attempts: [])
        }

        // A PROVIDER-FRONTING ROW NEEDS A MODEL, because proving is a dispatch
        // and a bare dispatch to such a row is refused — there is no provider to
        // pick, and therefore no key the probe worker could be handed. Said as
        // `not_attempted` rather than run and reported `not_proven`: cowork did
        // not look, and reporting a harness unable to write a file it was never
        // asked to write is a false statement about the harness. Prove
        // `opencode/<provider>/<model>` instead, which reaches the probe below
        // exactly as any other model-bearing name does.
        if configuration.backends[row]?.frontsProviders == true, ModelBackend(name) == nil {
            return render(
                name: name,
                transport: "cli",
                hands: "not_attempted",
                basis: "provider_required",
                attempts: [])
        }

        // Accepted CLI row — run the probe with the full asked-for name so a
        // model-bearing row reaches dispatch as `row/model`. Stop at first proof.
        let attempts = await probeCLI(named: name)
        let proven = attempts.contains { $0.outcome == .proof }
        return render(
            name: name,
            transport: "cli",
            hands: proven ? "proven" : "not_proven",
            basis: proven ? "written_file" : "dispatch",
            attempts: attempts)
    }

    // MARK: Probe

    private struct Attempt: Sendable {
        enum Outcome: String, Sendable {
            case proof
            case noFile = "no_file"
            case wrongContent = "wrong_content"
            case notRun = "not_run"
        }

        let outcome: Outcome
        /// Terminal `DispatchState.rawValue`, or `not_run` when no worker started.
        let ending: String

        var line: String { "\(outcome.rawValue)(\(ending))" }
    }

    /// Up to `maxAttempts` dispatches against an accepted CLI row. Stops at the
    /// first proof. Each attempt owns a fresh probe directory that is removed
    /// on every exit path.
    private func probeCLI(named name: String) async -> [Attempt] {
        var attempts: [Attempt] = []
        let bound = max(0, maxAttempts)
        for _ in 0..<bound {
            let attempt = await oneAttempt(backend: name)
            attempts.append(attempt)
            if attempt.outcome == .proof { break }
        }
        return attempts
    }

    private func oneAttempt(backend: String) async -> Attempt {
        let probeRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("cowork-hands-\(UUID().uuidString)", isDirectory: true)
        // Teardown on EVERY path — including a throw while judging or waiting.
        defer { try? FileManager.default.removeItem(at: probeRoot) }

        do {
            try FileManager.default.createDirectory(
                at: probeRoot, withIntermediateDirectories: true)
        } catch {
            return Attempt(outcome: .notRun, ending: "not_run")
        }

        let nonce = UUID().uuidString
        let proofName = "proof-\(UUID().uuidString).txt"
        let proofPath = probeRoot.appendingPathComponent(proofName).path
        // Contract lines first. Workers and the red set parse these keys with
        // sed; leading prose before `hands-file:` would invent a third "task"
        // when a log is split on that marker across two calls.
        let task = """
            hands-file: \(proofPath)
            hands-nonce: \(nonce)
            """

        let id: DispatchID
        do {
            id = try await dispatcher.dispatch(
                task: task,
                backend: backend,
                workspace: .granted(path: probeRoot.path))
        } catch {
            // Refused (or otherwise failed) before a worker started.
            return Attempt(outcome: .notRun, ending: "not_run")
        }

        guard let record = await registry.wait(id, for: Self.attemptWait),
              record.state.isTerminal
        else {
            // No terminal record — nothing reliable to judge the ending by.
            return Attempt(outcome: .notRun, ending: "not_run")
        }

        return evaluateProof(at: proofPath, nonce: nonce, ending: record.state.rawValue)
    }

    // MARK: Proof evaluation

    /// Decide `proof` / `wrong_content` / `no_file` from what is on disk at the
    /// path cowork named. Containment, not equality: a writer that appends a
    /// trailing newline still has hands.
    private func evaluateProof(at path: String, nonce: String, ending: String) -> Attempt {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            return Attempt(outcome: .noFile, ending: ending)
        }

        // A symlink is not a hand. `attributesOfItem` does NOT follow one, but
        // `Data(contentsOf:)` does — so without this guard a worker that could
        // not write inside its own workspace could plant a link at the proof
        // path aimed at a file it never wrote and be reported `proven`.
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        guard let type = attrs?[.type] as? FileAttributeType, type == .typeRegular else {
            return Attempt(outcome: .noFile, ending: ending)
        }

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return Attempt(outcome: .noFile, ending: ending)
        }

        let nonceData = Data(nonce.utf8)
        // CONTAINMENT, not equality. Measured: grok wrote 22 bytes for a
        // 21-byte nonce because its write tool appends a newline.
        if data.range(of: nonceData) != nil {
            return Attempt(outcome: .proof, ending: ending)
        }
        return Attempt(outcome: .wrongContent, ending: ending)
    }

    // MARK: Rendering

    private func render(
        name: String,
        transport: String,
        hands: String,
        basis: String,
        attempts: [Attempt]
    ) -> Answer {
        var lines: [Answer.Entry] = [
            RenderedField(name, within: Bound.backendBytes).displayEntry("backend"),
            .field("backend-id", .exact(name)),
            .field("transport", .exact(transport)),
            .field("hands", .exact(hands)),
            .field("hands-basis", .exact(basis)),
            .field("hands-attempts", .count(attempts.count)),
        ]
        // NUMBERED BY COWORK, and kept that way in both views. An array under
        // one key would be a name the text does not use, and the two views may
        // not disagree about what a key is called — so the schema declares the
        // family as a pattern instead.
        for (index, attempt) in attempts.enumerated() {
            lines.append(.field("hands-attempt-\(index + 1)", .exact(attempt.line)))
        }
        let revision = Capabilities.snapshotRevision(of: configuration)
        return Answer([.field("configuration-snapshot-revision", .exact(revision)),
                       .region("backend", Answer(lines), spacing: .block)])
    }
}

/// Whether a worker dies with the session that started it, or outlives it.
///
/// Two words and only two, because there is no third honest answer: either the
/// process that spawned the worker is holding it — its pipes, its wait, its
/// verdict — or the worker was separated from that process at the spawn and
/// somebody has to adopt it afterwards. A middle case would be a worker cowork
/// half-holds, which is a record nobody settles.
///
/// **`attached` is what an absent answer means, everywhere.** Every
/// configuration written before this key existed keeps behaving exactly as it
/// did, and a machine that upgrades does not silently start leaving processes
/// behind it.
public enum WorkerAttachment: String, Equatable, Sendable, Codable, CaseIterable {
    /// The worker's stdio are pipes the parent holds, and it dies with the
    /// parent — on `SIGPIPE` at its next write, once the parent's read ends have
    /// gone. Measured 2026-09-03, and it depends on the spawn resetting signal
    /// dispositions: a worker born with `SIGPIPE` ignored survives instead.
    case attached
    /// The worker leads its own SESSION, its stdio are files under the records
    /// store, and no descriptor of the parent's reaches it. It survives the
    /// parent's death, and the next cowork over the same records root adopts it.
    case detached

    /// What an absent answer means, at every layer.
    public static let standing = WorkerAttachment.attached

    /// The word this build reads, or `nil` for anything else.
    ///
    /// Named rather than taken off `init(rawValue:)` at the call sites, so the
    /// refusal that follows a `nil` can enumerate what was actually on offer.
    public static func named(_ word: String) -> WorkerAttachment? {
        WorkerAttachment(rawValue: word)
    }

    /// Both words, in a stable order, for a refusal that names what it wanted.
    public static var vocabulary: String {
        allCases.map(\.rawValue).sorted().joined(separator: " or ")
    }
}

/// The `[general]` table: cowork's own properties, as opposed to one backend's.
///
/// It is read before any `[cli.*]` or `[provider.*]` because that is what it is
/// for — the standing answer a row or a dispatch may then override. Closed like
/// every other table in this file: a misspelled key here would take effect as
/// silence, and silence at this layer is a machine-wide policy nobody set.
public struct GeneralSettings: Equatable, Sendable {
    /// Whether this machine's workers outlive the session that started them.
    public let workers: WorkerAttachment

    public init(workers: WorkerAttachment = .standing) {
        self.workers = workers
    }

    /// What a file naming no `[general]` table runs under.
    public static let `default` = GeneralSettings()

    /// The keys this table may hold, and nothing else.
    static let keys: Set<String> = ["workers"]
}

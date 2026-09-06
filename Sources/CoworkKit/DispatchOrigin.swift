import Darwin
import Foundation

/// The opaque agent session that launched the accepting cowork process.
///
/// It is a complete pair or it is absent. A provider without its native session
/// identifier (or the inverse) would give Sidecar a plausible-looking filter
/// that can silently file work into the wrong session.
public struct AgentSessionIdentity: Equatable, Sendable, Codable {
    public let providerID: String
    public let nativeSessionID: String

    public init(providerID: String, nativeSessionID: String) {
        self.providerID = providerID
        self.nativeSessionID = nativeSessionID
    }

    /// The session id belongs to the agent that launched this MCP server, not
    /// to a client that asks it to dispatch. Sidecar and cowork must keep this
    /// normalization in step: a disagreement makes one session look randomly
    /// different to the two ends of the same filter.
    ///
    /// `CODEX_THREAD_ID` is deliberately absent. It happens to equal
    /// `CODEX_SESSION_ID` today, but they are distinct concepts; accepting both
    /// would turn a coincidence into an alias and hide a future divergence.
    ///
    /// **It lives here rather than in the dispatcher because two things now ask
    /// it**, and they must never disagree. A record's `origin-agent-session` and
    /// the lineage root a reconnecting session is found by are the same
    /// observation of the same environment; two spellings of it would let a
    /// session's work be filed under one answer and looked for under the other.
    public static func observed(in environment: [String: String]) -> AgentSessionIdentity? {
        if let session = normalized(providerID: environment["SIDECAR_AGENT_CLIENT"],
                                    nativeSessionID: environment["SIDECAR_AGENT_SESSION_ID"]) {
            return session
        }
        if let session = normalized(providerID: "codex",
                                    nativeSessionID: environment["CODEX_SESSION_ID"]) {
            return session
        }
        if let session = normalized(providerID: "claude",
                                    nativeSessionID: environment["CLAUDE_CODE_SESSION_ID"]) {
            return session
        }
        return normalized(providerID: "copilot",
                          nativeSessionID: environment["COPILOT_AGENT_SESSION_ID"])
    }

    private static func normalized(providerID rawProviderID: String?,
                                   nativeSessionID rawNativeSessionID: String?)
        -> AgentSessionIdentity? {
        guard let providerID = trimmed(rawProviderID),
              let nativeSessionID = normalizedNativeSessionID(rawNativeSessionID) else {
            return nil
        }
        return AgentSessionIdentity(providerID: providerID, nativeSessionID: nativeSessionID)
    }

    private static func trimmed(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    private static func normalizedNativeSessionID(_ value: String?) -> String? {
        guard let trimmed = trimmed(value) else { return nil }
        let normalized = trimmed.precomposedStringWithCanonicalMapping
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
        guard normalized.count <= 64,
              !normalized.contains(":"),
              normalized.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
              }) else {
            return nil
        }
        return normalized
    }
}

/// Facts cowork observed about the process that accepted a dispatch.
///
/// The observation is made at admission and frozen with the record. It is not
/// caller input and no reader reconstructs it from its own process tree.
public struct DispatchOrigin: Equatable, Sendable, Codable {
    public let processID: pid_t
    public let startedAt: ProcessStartTime
    public let launcherProcessID: pid_t?
    public let launcherCommand: String?
    public let terminal: String?
    public let tmuxPane: String?
    public let workingDirectory: String
    /// The identity the accepting cowork process found in its own launch
    /// environment. Never reconstructed by a later reader.
    public let agentSession: AgentSessionIdentity?

    public init(processID: pid_t, startedAt: ProcessStartTime,
                launcherProcessID: pid_t?, launcherCommand: String?, terminal: String?,
                tmuxPane: String?, workingDirectory: String,
                agentSession: AgentSessionIdentity? = nil) {
        self.processID = processID
        self.startedAt = startedAt
        self.launcherProcessID = launcherProcessID
        self.launcherCommand = launcherCommand
        self.terminal = terminal
        self.tmuxPane = tmuxPane
        self.workingDirectory = workingDirectory
        self.agentSession = agentSession
    }
}

public extension DispatchOrigin {
    /// The birth observation as answer entries — the ONE spelling `status` and a
    /// `list` row now share.
    ///
    /// They were two copies of eleven interpolated lines, byte for byte
    /// identical and free to drift the moment either grew a field. Neither had
    /// any reason to differ, and the duplication was invisible because both were
    /// correct.
    ///
    /// **Absent is SAID, in cowork's own words.** A launcher nobody could see
    /// renders `none observed` rather than no line at all: an absent key would
    /// read as a build that does not report launchers, and the difference
    /// between "nothing was there" and "nobody looked" is exactly what a reader
    /// is entitled to. Both views keep it — the word is the value.
    static func entries(of origin: DispatchOrigin) -> [Answer.Entry] {
        func observed(_ text: String?) -> Answer.Scalar {
            text.map { Answer.Scalar.escaped($0) } ?? .exact("none observed")
        }
        return [
            .field("origin-process-id", .count(Int(origin.processID))),
            .field("origin-started-at-seconds", .count(Int(origin.startedAt.seconds))),
            .field("origin-started-at-microseconds",
                   .count(Int(origin.startedAt.microseconds))),
            .field("origin-launcher-process-id",
                   origin.launcherProcessID.map { Answer.Scalar.exact("\($0)") }
                       ?? .exact("none observed")),
            .field("origin-launcher-command-display", observed(origin.launcherCommand)),
            .field("origin-terminal-display", observed(origin.terminal)),
            .field("origin-tmux-pane-display", observed(origin.tmuxPane)),
            .field("origin-working-directory-display", .escaped(origin.workingDirectory)),
            .field("origin-agent-provider-display", observed(origin.agentSession?.providerID)),
            .field("origin-agent-session-display",
                   observed(origin.agentSession?.nativeSessionID)),
        ]
    }

    /// Every key the entries above can state, for a schema to declare.
    ///
    /// Read off one construction rather than written out a second time: a field
    /// added above appears here without anybody remembering to add it, which is
    /// the whole reason it is a function of an origin rather than a list.
    static var schemaProperties: [AnswerSchema.Property] {
        entries(of: DispatchOrigin(
            processID: 0,
            startedAt: ProcessStartTime(seconds: 0, microseconds: 0),
            launcherProcessID: nil, launcherCommand: nil, terminal: nil,
            tmuxPane: nil, workingDirectory: "")).map { entry in
                guard case let .field(key, value, _, _) = entry.content else {
                    return AnswerSchema.Property("", .string)
                }
                if case .count = value { return AnswerSchema.Property(key, .number) }
                return AnswerSchema.Property(key, .string)
            }
    }
}

/// The dispatch's OWN start, beside the origin's, from one spelling for both
/// readers.
///
/// `origin-started-at-*` is when the session that asked was born, and a
/// session open since the morning dispatches all afternoon. A reader that
/// took it for the dispatch's start counted a lane dispatched at 15:19 as two
/// hours and forty minutes old the moment it appeared. The record has known
/// the worker's start since it began carrying the worker; this is where it is
/// said. Seconds and microseconds stay separate for the reason the origin's
/// do: the pair is an identity, and a date rounds it.
///
/// A record with no worker yet states no line: nothing has started, and a
/// zero would read as 1970.
public enum WorkerStart {
    public static func entries(of worker: RecordedWorker?) -> [Answer.Entry] {
        guard let worker else { return [] }
        return [
            .field("worker-started-at-seconds", .count(Int(worker.started.seconds))),
            .field("worker-started-at-microseconds", .count(Int(worker.started.microseconds))),
        ]
    }

    /// Every key the entries above can state, for a schema to declare — read
    /// off one construction, as the origin's are.
    public static var schemaProperties: [AnswerSchema.Property] {
        entries(of: RecordedWorker(pid: 0,
                                   started: ProcessStartTime(seconds: 0, microseconds: 0),
                                   group: 0)).map { entry in
            guard case let .field(key, _, _, _) = entry.content else {
                return AnswerSchema.Property("", .string)
            }
            return AnswerSchema.Property(key, .number)
        }
    }
}

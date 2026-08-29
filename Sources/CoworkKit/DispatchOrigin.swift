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

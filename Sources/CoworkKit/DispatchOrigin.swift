import Darwin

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

    public init(processID: pid_t, startedAt: ProcessStartTime,
                launcherProcessID: pid_t?, launcherCommand: String?, terminal: String?,
                tmuxPane: String?, workingDirectory: String) {
        self.processID = processID
        self.startedAt = startedAt
        self.launcherProcessID = launcherProcessID
        self.launcherCommand = launcherCommand
        self.terminal = terminal
        self.tmuxPane = tmuxPane
        self.workingDirectory = workingDirectory
    }
}

import ArgumentParser

public struct WorkerCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "worker",
    abstract: "Serve tell_parent, ask_parent and finish for this worker.",
  )
  @OptionGroup public var options: BinaryOptions
  /// Answer through the official MCP SDK at protocol 2026-07-28, as
  /// `stdio --sdk` does. Hidden while the two run side by side; a daemon
  /// starts its workers this way only for a session that asked for it.
  @Flag(help: .hidden)
  public var sdk = false
  public init() {}
  public func run() async throws {
    if sdk {
      try await BinaryRuntime.sdkSession(options, worker: true)
    } else {
      try await BinaryRuntime.session(options, worker: true)
    }
  }
}

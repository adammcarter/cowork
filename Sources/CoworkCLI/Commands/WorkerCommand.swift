import ArgumentParser

public struct WorkerCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "worker",
    abstract: "Serve tell_parent, ask_parent and finish for this worker.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run(on host: any BinaryHosting) async throws {
    try await BinaryRuntime.session(options, worker: true, on: host)
  }
}

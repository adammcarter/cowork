import ArgumentParser

public struct StopCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "stop",
    abstract: "Stop only the daemon at the configured socket.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run(on host: any BinaryHosting) async throws {
    try await BinaryRuntime.stop(options, on: host)
  }
}

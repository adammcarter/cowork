import ArgumentParser

public struct StatusCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "status",
    abstract: "Report the configured daemon without starting one.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run(on host: any BinaryHosting) async throws {
    try await BinaryRuntime.status(options, on: host)
  }
}

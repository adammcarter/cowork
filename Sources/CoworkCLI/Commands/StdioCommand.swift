import ArgumentParser

public struct StdioCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "stdio",
    abstract: "Serve MCP on stdin and stdout.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run(on host: any BinaryHosting) async throws {
    try await BinaryRuntime.session(options, worker: false, on: host)
  }
}

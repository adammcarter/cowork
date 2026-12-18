import ArgumentParser

public struct StdioCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "stdio",
    abstract: "Serve MCP on stdin and stdout.",
  )
  @OptionGroup public var options: BinaryOptions
  /// Answer through the official MCP SDK at protocol 2026-07-28, beside the
  /// hand-rolled server rather than instead of it. Hidden while the two run
  /// side by side; without it `stdio` is exactly what it was.
  @Flag(help: .hidden)
  public var sdk = false
  public init() {}
  public func run() async throws {
    if sdk {
      try await BinaryRuntime.sdkSession(options, worker: false)
    } else {
      try await BinaryRuntime.session(options, worker: false)
    }
  }
}

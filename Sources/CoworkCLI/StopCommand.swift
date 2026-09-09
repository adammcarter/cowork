import ArgumentParser

public struct StopCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "stop",
    abstract: "Stop only the daemon at the configured socket.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run() async throws {
    try await BinaryRuntime.stop(options)
  }
}

import ArgumentParser

public struct StatusCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "status",
    abstract: "Report the configured daemon without starting one.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run() async throws {
    try await BinaryRuntime.status(options)
  }
}

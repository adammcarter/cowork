import ArgumentParser

public struct ConnectCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "connect",
    abstract: "Attach to the shared daemon, starting it if absent.",
  )
  @OptionGroup public var options: BinaryOptions
  public init() {}
  public func run() async throws {
    try await BinaryRuntime.session(options, worker: false)
  }
}

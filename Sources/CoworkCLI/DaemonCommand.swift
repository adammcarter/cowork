import ArgumentParser

public struct DaemonCommand: AsyncParsableCommand {
  public static let configuration = CommandConfiguration(
    commandName: "daemon",
    abstract: "Run the daemon; --detach starts it in the background.",
    subcommands: [
      StopCommand.self,
      StatusCommand.self,
    ],
  )
  @OptionGroup public var options: BinaryOptions
  @Flag public var detach = false
  public init() {}
  public func run() async throws {
    if detach {
      let client = try await SessionConnector(host: LocalConnection()).connect(options.hello())
      await client.close()
    } else {
      try await BinaryRuntime.serve(options)
    }
  }
}

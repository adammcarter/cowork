import ArgumentParser

public struct DaemonCommand: HostedCommand {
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
  public func run(on host: any BinaryHosting) async throws {
    if detach {
      let client = try await SessionConnector(host: host.connection(), clock: host.clock)
        .connect(options.hello(on: host))
      await client.close()
    } else {
      try await BinaryRuntime.serve(options, on: host)
    }
  }
}

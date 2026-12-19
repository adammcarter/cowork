import ArgumentParser

public struct ServeCommand: HostedCommand {
  public static let configuration = CommandConfiguration(
    commandName: "serve",
    abstract: "Run the shared daemon in the foreground.",
  )
  @OptionGroup public var options: BinaryOptions
  @Flag(help: "Detach into a new session; used by automatic startup.")
  public var detach = false
  public init() {}
  public func run(on host: any BinaryHosting) async throws {
    try await BinaryRuntime.serve(options, detached: detach, on: host)
  }
}

import ArgumentParser

/// A verb that does its work against a host it is handed.
///
/// Its plain `run()` stays ArgumentParser's own, which asks for the verb's
/// help: without a host there is nothing for it to reach.
public protocol HostedCommand: AsyncParsableCommand {
  func run(on host: any BinaryHosting) async throws
}

import ArgumentParser
import CoworkDaemon
import CoworkTransport
import Foundation

public struct BinaryOptions: ParsableArguments, Sendable {
  @Option(help: "Configuration file; then COWORK_CONFIG, then ~/.cowork/config.toml.")
  public var config: String?
  @Option(help: "Records root; then COWORK_RECORDS, then ~/.cowork/dispatches.")
  public var records: String?
  public init() {}
  func hello() throws -> SessionHello {
    let process = ThisProcess()
    let paths = try BinaryPaths(
      config: config,
      records: records,
      environment: process.environment,
      home: FileManager.default.homeDirectoryForCurrentUser.path,
      directory: process.workingDirectory,
    )
    return Introduction(of: process).hello(
      recordsPath: paths.records,
      configurationPath: paths.configuration,
    )
  }
}

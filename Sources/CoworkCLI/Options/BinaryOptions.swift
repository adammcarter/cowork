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
    try BinaryHost.requireLive()
    let process = ThisProcess()
    let paths = try BinaryPaths(
      config: config,
      records: records,
      environment: process.environment,
      home: FileManager.default.homeDirectoryForCurrentUser.path,
      directory: process.workingDirectory,
    )
    // The label is read HERE, on the session's side, so the daemon and this
    // session file and scope its work under one name. A configuration that will
    // not load names no variables: the session is filed exactly as before, and
    // the daemon says what is wrong with the file when it attaches.
    let labels = (try? ConfigurationFile(at: paths.configuration).read())?.general
      .sessionLabels ?? []
    return Introduction(of: process).hello(
      recordsPath: paths.records,
      configurationPath: paths.configuration,
      labelledBy: labels,
    )
  }
}

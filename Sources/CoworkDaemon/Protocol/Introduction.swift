import CoworkContract
import CoworkTransport

/// THE FIRST LINE, composed from what this process actually is.
///
/// Everything in it is stated by the session, because the daemon can observe
/// none of it: the environment travels whole, the build is the digest of this
/// binary's own bytes, and where that binary lives is what tells a NEW INSTALL
/// from a STRAY. A plain value over two protocols, so every rule about what a
/// session says is provable without a process or a socket.
public struct Introduction: Sendable {
  private let process: any ProcessDescribing
  private let builds: any BuildNaming

  public init(
    of process: any ProcessDescribing = ThisProcess(),
    naming builds: any BuildNaming = ExecutableDigest(),
  ) {
    self.process = process
    self.builds = builds
  }

  public func hello(
    recordsPath: String,
    configurationPath: String,
    labelledBy names: [String] = [],
  ) -> SessionHello {
    let executable = process.executablePath
    return SessionHello(
      processID: process.processID,
      workingDirectory: process.workingDirectory,
      environment: process.environment,
      recordsPath: recordsPath,
      configurationPath: configurationPath,
      build: builds.build(of: executable),
      executablePath: executable,
      lineage: SessionLabel.first(of: names, in: process.environment),
    )
  }
}

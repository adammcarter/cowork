import CoworkContract
import CoworkDaemon
import CoworkTransport

/// What a session says about itself, for the tests that need a hello and not a
/// whole daemon around it.
public enum StatedHello {
  public static let build = "sha-this-build"
  public static let ownPath = "/usr/local/bin/cowork"
  public static let recordsPath = "/records"

  public static func says(
    session: String? = "s_one",
    pid: Int32 = 900,
    at workingDirectory: String = "/work/one",
    environment: [String: String] = [:],
    recordsPath: String = StatedHello.recordsPath,
    configurationPath: String = "/config/config.toml",
    build: String = StatedHello.build,
    executablePath: String? = StatedHello.ownPath,
  ) -> SessionHello {
    var stated = environment
    stated[SessionHello.lineageVariable] = session
    return SessionHello(
      processID: pid,
      workingDirectory: workingDirectory,
      environment: stated,
      recordsPath: recordsPath,
      configurationPath: configurationPath,
      build: build,
      executablePath: executablePath,
    )
  }

  /// The same hello as one newline-terminated line, ready to be said on a wire.
  public static func line(_ hello: SessionHello) throws -> [UInt8] {
    try WireCoder().encode(hello) + [UInt8(ascii: "\n")]
  }
}

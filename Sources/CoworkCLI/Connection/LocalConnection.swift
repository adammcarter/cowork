import CoworkDaemon
import CoworkFiles
import CoworkTools
import CoworkTransport
import Darwin
import Foundation

actor LocalConnection: BinaryConnecting {
  private var starting: Int32?
  private var status: Int32?
  func open(_ hello: SessionHello) throws -> (any DaemonLink)? {
    guard let descriptor = try UnixConnecting().open(configuration: hello.configurationPath)
    else { return nil }
    return daemonClient(
      over: DescriptorChannel(descriptor: descriptor, owning: true),
      preservingGreeting: true,
    )
  }

  func start(_ hello: SessionHello) throws {
    guard let executable = hello.executablePath else {
      throw BinaryFailure(DaemonStartFailure.executableUnknown, status: 70)
    }
    let paths = DaemonPaths(configuration: hello.configurationPath)
    let directory = URL(filePath: paths.directory)
    do {
      try FilePermissions.createDirectories(at: directory)
      let path = URL(filePath: paths.log)
      if !FileManager.default.fileExists(atPath: path.path) {
        guard FileManager.default.createFile(
          atPath: path.path,
          contents: nil,
          attributes: [.posixPermissions: 0o600],
        )
        else { throw CocoaError(.fileWriteUnknown) }
      }
      starting = try DetachedSpawn().start(
        executable: executable,
        arguments: [
          "serve",
          "--detach",
          "--config",
          hello.configurationPath,
          "--records",
          hello.recordsPath,
        ],
        environment: hello.environment,
        log: path.path,
      )
      status = nil
    } catch { throw BinaryFailure(
      DaemonStartFailure.startupFailed("\(error)"),
      status: 74,
    ) }
  }

  /// Only the process this connection spawned, and only while it has not
  /// exited: it is our child and unreaped, so its pid cannot belong to anyone
  /// else yet. A stop signal is a deliberate stop, drained as any other.
  func stopStarted() {
    guard let starting, startupStatus() == nil else { return }
    kill(starting, SIGTERM)
  }

  func startupStatus() -> Int32? {
    if let status {
      return status
    }
    guard let starting else { return nil }
    var result: Int32 = 0
    guard waitpid(starting, &result, WNOHANG) == starting else { return nil }
    let signal = result & 0x7F
    status = signal == 0 ? (result >> 8) & 0xFF : 128 + signal
    return status
  }
}

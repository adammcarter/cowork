import Darwin

/// WHERE THE SOCKET IS, and whether the kernel will have it.
///
/// Beside the configuration file, because that is what a cowork IS: one daemon
/// per configuration, and a session pointing its configuration somewhere else
/// gets a daemon of its own for free — which is what keeps a test's daemon off
/// the owner's socket without anybody remembering to arrange it.
///
/// A plain value with no socket anywhere near it, so every rule about where the
/// socket lives and what will not fit is provable by naming a path.
public struct SocketAddress: Equatable, Sendable {
  /// `sun_path` is 104 bytes on Darwin, and one of them is the terminator.
  public static let ceiling = MemoryLayout<sockaddr_un>.size
    - MemoryLayout<UInt8>.size * 2 - 1

  /// The socket file itself, owner-only.
  public let path: String
  /// The owner-only directory it sits in.
  public let directory: String

  public init(forConfigurationAt configuration: String) throws(SocketRefusal) {
    let paths = DaemonPaths(configuration: configuration)
    guard paths.socket.utf8.count <= Self.ceiling else {
      throw .pathTooLongForASocket(paths.socket, ceiling: Self.ceiling)
    }
    path = paths.socket
    directory = paths.directory
  }
}

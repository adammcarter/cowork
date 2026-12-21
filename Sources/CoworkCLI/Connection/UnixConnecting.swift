import CoworkDaemon
import CoworkTransport
import Darwin

/// Socket acquisition only; framing and greeting belong to the existing client.
/// A descriptor it hands over is connected to a process of this user's.
struct UnixConnecting: Sendable {
  var identifying: any PeerIdentifying = KernelPeerIdentity()

  func open(configuration: String) throws -> Int32? {
    let address = try SocketAddress(forConfigurationAt: configuration)
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw BinaryFailure(
      DaemonControlFailure.socketUnavailable(errno),
      status: 74,
    ) }
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    var target = sockaddr_un()
    target.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &target.sun_path) { $0.copyBytes(from: Array(address.path.utf8)) }
    let result = withUnsafePointer(to: &target) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard result == 0 else {
      let code = errno
      close(descriptor)
      if code == ENOENT || code == ECONNREFUSED {
        return nil
      }
      throw BinaryFailure(
        DaemonControlFailure.connectFailed(path: address.path, errno: code),
        status: 74,
      )
    }
    do { try demandOurs(descriptor) } catch {
      close(descriptor)
      throw error
    }
    return descriptor
  }

  // @use-case:binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#peer-proven-first
  /// Asked of the kernel before anything is written: what follows on this
  /// socket is the session's whole environment.
  private func demandOurs(_ descriptor: Int32) throws(BinaryFailure) {
    guard let uid = try? identifying.uid(of: descriptor) else {
      throw BinaryFailure(DaemonControlFailure.peerUnidentified, status: 74)
    }
    guard uid == geteuid() else {
      throw BinaryFailure(DaemonControlFailure.peerNotOurs(uid), status: 74)
    }
  }
  // @use-case:end binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#peer-proven-first
}

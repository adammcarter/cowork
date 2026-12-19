import CoworkDaemon
import CoworkTransport
import Darwin

/// Socket acquisition only; framing and greeting belong to the existing client.
struct UnixConnecting: Sendable {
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
    return descriptor
  }
}

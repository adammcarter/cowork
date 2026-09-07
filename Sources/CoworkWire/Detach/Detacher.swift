import Darwin
import Foundation

/// `Detaching` on the real thing: `setsid`, `chdir` and a file saying who is
/// serving. Three syscalls and one write, and nothing else in this package
/// touches any of them.
public struct Detacher: Detaching {
  /// Where the daemon goes when it leaves the directory it was started in.
  /// The root, because it is the one directory nobody will remove under it.
  private let destination: String

  public init(leavingFor destination: String = "/") {
    self.destination = destination
  }

  public func takeOwnSession() throws(DetachRefusal) -> Int32 {
    // Only an existing SESSION leader is already detached. A process group
    // leader in somebody else's session receives EPERM and must refuse startup.
    if getsid(0) == getpid() {
      return getpid()
    }
    let session = setsid()
    guard session >= 0 else {
      throw .couldNotTakeSession(reason: String(cString: strerror(errno)))
    }
    return session
  }

  public func leaveStartingDirectory() -> String {
    _ = chdir(destination)
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    return buffer.withUnsafeMutableBufferPointer { out in
      getcwd(out.baseAddress, out.count).flatMap { String(validatingCString: $0) }
    } ?? destination
  }

  public func recordServingProcess(at path: String) throws(DetachRefusal) -> Int32 {
    let serving = getpid()
    do {
      try FileManager.default.createDirectory(
        at: URL(filePath: path).deletingLastPathComponent(),
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
      // Atomically, so a stale pid left by a daemon that died is REPLACED
      // rather than half-overwritten: a reader that catches the file mid-write
      // would address a process id that never existed.
      try "\(serving)\n".write(toFile: path, atomically: true, encoding: .utf8)
    } catch {
      throw .couldNotSayWhoIsServing(path: path, reason: "\(error)")
    }
    return serving
  }
}

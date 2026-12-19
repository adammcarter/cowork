import CoworkFiles
import Darwin
import Foundation

/// `Detaching` on the real thing: `setsid`, `chdir` and a file saying who is
/// serving. Three syscalls and one write, and nothing else in this package
/// touches any of them.
public struct Detacher: Detaching {
  /// Where the daemon goes when it leaves the directory it was started in.
  /// The root, because it is the one directory nobody will remove under it.
  private let destination: String
  /// Moves this process's working directory; `chdir` unless a test hands in
  /// a directory of its own, since the real one belongs to the whole process.
  private let changeDirectory: @Sendable (String) -> Void
  /// Where this process's working directory is now; `getcwd` unless a test
  /// hands in a directory of its own.
  private let currentDirectory: @Sendable () -> String?

  public init(leavingFor destination: String = "/") {
    self.init(
      leavingFor: destination,
      changeDirectory: { _ = chdir($0) },
      currentDirectory: {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        return buffer.withUnsafeMutableBufferPointer { out in
          getcwd(out.baseAddress, out.count).flatMap { String(validatingCString: $0) }
        }
      },
    )
  }

  init(
    leavingFor destination: String,
    changeDirectory: @escaping @Sendable (String) -> Void,
    currentDirectory: @escaping @Sendable () -> String?,
  ) {
    self.destination = destination
    self.changeDirectory = changeDirectory
    self.currentDirectory = currentDirectory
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
    changeDirectory(destination)
    return currentDirectory() ?? destination
  }

  public func recordServingProcess(at path: String) throws(DetachRefusal) -> Int32 {
    let serving = getpid()
    do {
      try FilePermissions.createDirectories(at: URL(filePath: path).deletingLastPathComponent())
      // Atomically, so a stale pid left by a daemon that died is REPLACED
      // rather than half-overwritten: a reader that catches the file mid-write
      // would address a process id that never existed.
      try "\(serving)\n".write(toFile: path, atomically: true, encoding: .utf8)
      try FilePermissions.stripACL(at: path)
    } catch {
      throw .couldNotSayWhoIsServing(path: path, reason: "\(error)")
    }
    return serving
  }

  // @use-case:daemon.detachment.the-serving-note-goes-with-the-daemon#withdraw-only-this-process
  public func withdrawServingProcess(at path: String) {
    guard
      let written = try? String(contentsOfFile: path, encoding: .utf8),
      written.trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpid())"
    else {
      return
    }

    unlink(path)
  }
  // @use-case:end daemon.detachment.the-serving-note-goes-with-the-daemon#withdraw-only-this-process
}

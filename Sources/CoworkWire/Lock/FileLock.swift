import Darwin
import Foundation

/// `Locking` on a file held with `flock` for the daemon's serving tenure.
///
/// The kernel releases an `flock` when the holder's last descriptor closes, and
/// a process that died has no descriptors left — so a lock abandoned by a
/// daemon that crashed is granted to the next taker, while a live holder's is
/// refused. That is the whole reason the lock is a lock rather than a file that
/// exists: a file that exists cannot tell those two apart, and the version that
/// guesses sometimes locks a user out of their own machine forever.
public struct FileLock: Locking {
  public init() {}

  public func take(for configurationPath: String) throws(LockRefusal) -> any LockHolding {
    let paths = DaemonPaths(configuration: configurationPath)
    do {
      try FileManager.default.createDirectory(
        at: URL(filePath: paths.directory),
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
    } catch {
      throw .unreachable(path: paths.directory, reason: "\(error)")
    }
    let descriptor = open(paths.lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else {
      throw .unreachable(path: paths.lock, reason: String(cString: strerror(errno)))
    }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      throw .alreadyServed(paths.lock)
    }
    return HeldFile(path: paths.lock, descriptor: descriptor)
  }
}

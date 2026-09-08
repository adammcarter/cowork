import CoworkFiles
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
  private let attempting: any LockAttempting
  private let inspecting: any FileStatusReading

  public init(
    attempting: any LockAttempting = KernelLockAttempt(),
    inspecting: any FileStatusReading = KernelFileStatus(),
  ) {
    self.attempting = attempting
    self.inspecting = inspecting
  }

  public func take(for configurationPath: String) throws(LockRefusal) -> any LockHolding {
    let paths = DaemonPaths(configuration: configurationPath)
    let descriptor: Int32
    do {
      descriptor = try SecureLockFile(path: paths.lock, inspecting: inspecting).open()
    } catch {
      throw .unreachable(path: paths.lock, reason: "\(error)")
    }
    if let code = attempting.exclusive(descriptor) {
      close(descriptor)
      if code == EWOULDBLOCK {
        throw .alreadyServed(paths.lock)
      }
      throw .unreachable(path: paths.lock, reason: "flock errno \(code) at \(paths.lock)")
    }
    return HeldFile(path: paths.lock, descriptor: descriptor)
  }
}

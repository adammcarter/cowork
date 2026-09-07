import Darwin
import Foundation

/// Separate opens contend in the kernel, including opens in another process.
/// The lock inode outlives record removal; unlinking a held lock splits exclusion.
struct FileDispatchExclusion: DispatchExcluding {
  let root: URL

  func take(_ id: DispatchID) async throws(RecordStoreFailure) -> any DispatchLockHolding {
    let directory = root.appending(path: "dispatches/.locks")
    do {
      try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
    } catch { throw .unwritable(id, "\(error)") }
    let descriptor = open(
      directory.appending(path: "\(id.value).lock").path,
      O_CREAT | O_RDWR | O_CLOEXEC,
      0o600,
    )
    guard descriptor >= 0 else { throw .unwritable(id, String(cString: strerror(errno))) }
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      let failure = errno
      guard failure == EWOULDBLOCK || failure == EINTR else {
        _ = close(descriptor)
        throw .unwritable(id, String(cString: strerror(failure)))
      }
      do {
        try await Task.sleep(for: .milliseconds(2))
      } catch {
        _ = close(descriptor)
        throw .unwritable(id, "cancelled while waiting for record lock")
      }
    }
    return FileDispatchLock(descriptor: descriptor)
  }
}

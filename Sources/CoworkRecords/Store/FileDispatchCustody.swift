import CoworkContract
import Darwin
import Foundation

/// Removal takes the daemon's existing draining claim, without waiting for a
/// live owner. The claim lives outside the directory being removed.
struct FileDispatchCustody: DispatchExcluding {
  let root: URL

  func take(_ id: DispatchID) throws(RecordStoreFailure) -> any DispatchLockHolding {
    try LegacyRecordRoot(root: root).requireNative(for: id)
    let directory = root.appending(path: ".draining/run")
    do {
      try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700],
      )
    } catch { throw .unwritable(id, "\(error)") }
    let descriptor = open(
      directory.appending(path: "\(id.value).lock").path,
      O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
      0o600,
    )
    guard descriptor >= 0 else { throw .unwritable(id, String(cString: strerror(errno))) }
    var file = stat()
    guard fstat(descriptor, &file) == 0, file.st_mode & S_IFMT == S_IFREG,
          file.st_uid == geteuid(), file.st_nlink == 1, file.st_mode & 0o077 == 0
    else {
      close(descriptor)
      throw .unwritable(id, "untrusted dispatch custody lock")
    }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      let failure = errno
      close(descriptor)
      if failure == EWOULDBLOCK {
        throw .custodyHeld(id)
      }
      throw .unwritable(id, String(cString: strerror(failure)))
    }
    return FileDispatchLock(descriptor: descriptor)
  }
}

import Darwin

struct FileDispatchLock: DispatchLockHolding {
  let descriptor: Int32

  func release() {
    _ = flock(descriptor, LOCK_UN)
    _ = close(descriptor)
  }
}

import Darwin

/// One `flock` held, and the descriptor that holds it.
///
/// The descriptor must live for as long as the daemon serves: closing it
/// releases the lock, and a lock nobody holds is two daemons on one records
/// root. Closing it exactly once matters as much — a descriptor closed twice
/// is a descriptor somebody else has since been given.
actor HeldFile: LockHolding {
  nonisolated let path: String
  private let descriptor: Int32
  private var released = false

  init(path: String, descriptor: Int32) {
    self.path = path
    self.descriptor = descriptor
  }

  func release() {
    guard !released else { return }
    released = true
    // A fork can temporarily inherit this open-file description before exec.
    // Explicitly surrender custody even while that duplicate still exists.
    _ = flock(descriptor, LOCK_UN)
    close(descriptor)
  }
}

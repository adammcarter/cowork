import Darwin
import Foundation

/// One `flock` held, and the descriptor that holds it.
///
/// The descriptor must live for as long as the daemon serves: closing it
/// releases the lock, and a lock nobody holds is two daemons on one records
/// root. Closing it exactly once matters as much — a descriptor closed twice
/// is a descriptor somebody else has since been given.
final class HeldFile: LockHolding, @unchecked Sendable {
  let path: String
  private let descriptor: Int32
  private let guarded = NSLock()
  private var released = false

  init(path: String, descriptor: Int32) {
    self.path = path
    self.descriptor = descriptor
  }

  func release() {
    let first: Bool = guarded.withLock {
      guard !released else { return false }
      released = true
      return true
    }
    guard first else { return }
    close(descriptor)
  }
}

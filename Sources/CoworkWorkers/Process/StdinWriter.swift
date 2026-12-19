import CoworkTransport
import Darwin
import Foundation

/// Owns the write descriptor. Every syscall and close is serialized by the actor;
/// a full pipe suspends on readiness and never occupies an executor.
actor StdinWriter {
  private let handle: FileHandle
  private let readiness: Readiness
  private let waiter = Waiter()
  private var closed = false

  init(_ handle: FileHandle, readiness: Readiness = .shared) throws {
    self.handle = handle
    self.readiness = readiness
    let descriptor = handle.fileDescriptor
    let flags = fcntl(descriptor, F_GETFL)
    guard flags >= 0,
          fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
          fcntl(descriptor, F_SETNOSIGPIPE, 1) == 0
    else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }

  private var writing = false
  /// The launch's own task, written first, and every byte that has reached
  /// the pipe since: the task's and any frame written after it.
  private var taskBytes = 0
  private var written = 0

  /// Whether the task was read whole, given how many of the bytes written are
  /// still unread. A pipe is first in, first out, so the task has been read
  /// once no more is unread than was written after it; a task that never
  /// wholly left cowork was never read. True when there was none.
  func taskWasTaken(unread: Int) -> Bool {
    written - unread >= taskBytes
  }

  /// Whether the whole task reached the pipe: all that can be said when what
  /// is left in it cannot be counted.
  var taskWasHandedOver: Bool {
    written >= taskBytes
  }

  func feed(_ data: Data?, keepOpen: Bool) async {
    if let data {
      taskBytes = data.count
      try? await write(data)
    }
    if !keepOpen {
      await close()
    }
  }

  func write(_ data: Data) async throws(InputFailure) {
    guard !closed else { throw .closed }
    guard !writing else { throw .busy }
    writing = true
    defer { writing = false }
    var offset = 0
    while offset < data.count {
      guard !closed, !Task.isCancelled else { throw .closed }
      let count = data.withUnsafeBytes {
        Darwin.write(
          handle.fileDescriptor,
          $0.baseAddress?.advanced(by: offset),
          min(64 * 1024, $0.count - offset),
        )
      }
      if count > 0 {
        offset += count
        written += count
      } else if count < 0, errno == EINTR {
        continue
      } else if count < 0, errno == EAGAIN || errno == EWOULDBLOCK {
        guard await readiness.writable(handle.fileDescriptor, as: waiter) == .ready else {
          throw .closed
        }
      } else {
        throw .failed
      }
    }
  }

  func close() async {
    guard !closed else { return }
    closed = true
    await readiness.forget(waiter)
    try? handle.close()
  }

  func release() async {
    await readiness.release(waiter)
  }
}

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
  /// The launch's own task: how many bytes it is, and how many reached the
  /// pipe. A worker that exits mid-write leaves these apart, and the settlement
  /// refuses to call that a success.
  private var taskBytes = 0
  private var taskDelivered = 0
  /// How much of the most recent write left cowork, whether or not it finished.
  private var delivered = 0

  /// Whether the whole task reached the pipe. True when there was none.
  var taskWasTaken: Bool {
    taskDelivered >= taskBytes
  }

  func feed(_ data: Data?, keepOpen: Bool) async {
    if let data {
      taskBytes = data.count
      try? await write(data)
      taskDelivered = delivered
    }
    if !keepOpen {
      await close()
    }
  }

  func write(_ data: Data) async throws(InputFailure) {
    delivered = 0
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
        delivered = offset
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

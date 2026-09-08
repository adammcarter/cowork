import CoworkReadiness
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

  func feed(_ data: Data?) async {
    if let data {
      var offset = 0
      while !closed, !Task.isCancelled, offset < data.count {
        let count = data.withUnsafeBytes {
          Darwin.write(
            handle.fileDescriptor,
            $0.baseAddress?.advanced(by: offset),
            min(64 * 1024, $0.count - offset),
          )
        }
        if count > 0 {
          offset += count
        } else if count < 0, errno == EINTR {
          continue
        } else if count < 0, errno == EAGAIN || errno == EWOULDBLOCK {
          guard await readiness.writable(handle.fileDescriptor, as: waiter) == .ready else { break }
        } else {
          break
        }
      }
    }
    await close()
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

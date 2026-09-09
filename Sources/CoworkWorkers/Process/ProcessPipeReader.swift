import CoworkRecords
import CoworkTransport
import Darwin
import Foundation

/// A nonblocking pipe reader. Its only waits are readiness or output capacity;
/// closing is serialized with reads, and its owner joins the task before ending.
actor ProcessPipeReader {
  private let handle: FileHandle
  private let readiness: Readiness
  private let waiter = Waiter()
  private var closed = false
  private var sendingBytes = 0
  private var reading: Task<Void, Never>?
  private var closing: Task<Void, Never>?

  init(_ handle: FileHandle, readiness: Readiness = .shared) throws {
    self.handle = handle
    self.readiness = readiness
    let flags = fcntl(handle.fileDescriptor, F_GETFL)
    guard flags >= 0, fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
  }

  func start(
    into output: any ProcessOutputSending,
    as stream: WorkerStream,
    completed: @escaping @Sendable () async -> Void,
  ) {
    guard reading == nil else { return }
    reading = Task {
      await read(into: output, as: stream)
      await close()
      await readiness.release(waiter)
      await completed()
    }
  }

  /// Stop further reads and preserve a final bounded chunk even if the reader
  /// task has not been scheduled since the worker wrote. Subtract any send
  /// still in flight so this pipe retains at most one 64 KiB allowance.
  func finishReading() async -> Data? {
    guard !closed else { return nil }
    closed = true
    let bytes = readAvailable(maximum: 64 * 1024 - sendingBytes)
    await close()
    return bytes
  }

  func close() async {
    if let closing {
      await closing.value
      return
    }
    closed = true
    let closing = Task {
      await readiness.forget(waiter)
      try? handle.close()
    }
    self.closing = closing
    await closing.value
  }

  func joined() async {
    await reading?.value
  }

  private func readAvailable(maximum: Int) -> Data? {
    guard maximum > 0 else { return nil }
    var buffer = [UInt8](repeating: 0, count: maximum)
    while true {
      let count = buffer.withUnsafeMutableBytes {
        Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count)
      }
      if count > 0 {
        return Data(buffer[..<count])
      }
      if count < 0, errno == EINTR {
        continue
      }
      return nil
    }
  }

  private func read(into output: any ProcessOutputSending, as stream: WorkerStream) async {
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while !closed {
      let count = buffer.withUnsafeMutableBytes {
        Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count)
      }
      if count > 0 {
        sendingBytes = count
        let accepted = await output.send(Data(buffer[..<count]), from: stream)
        sendingBytes = 0
        guard accepted else { break }
      } else if count == 0 {
        break
      } else if errno == EINTR {
        continue
      } else if errno == EAGAIN || errno == EWOULDBLOCK {
        guard await readiness.readable(handle.fileDescriptor, as: waiter) == .ready else { break }
      } else {
        break
      }
    }
  }
}

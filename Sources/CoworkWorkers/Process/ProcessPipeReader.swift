import CoworkContract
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
  /// What cowork saw happen to this channel. Nothing until the read loop
  /// leaves, and never overwritten afterwards.
  private var ending: StreamEnding?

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
  ///
  /// Being stopped while still open is a forced cutoff — somebody else holds
  /// the write end, and calling that an end-of-file would claim the worker had
  /// finished speaking when cowork stopped listening. The exception is a final
  /// read that reaches end-of-file here: the writer had already closed, and
  /// only a scheduler turn was missing. That is evidence, not a schedule.
  func finishReading() async -> Data? {
    guard !closed else { return nil }
    closed = true
    var allowance = 64 * 1024 - sendingBytes
    var kept = Data()
    var reachedEnd = false
    while allowance > 0 {
      let last = readAvailable(maximum: allowance)
      guard let bytes = last.bytes else {
        reachedEnd = last.reachedEnd
        break
      }
      kept.append(bytes)
      allowance -= bytes.count
    }
    record(reachedEnd ? .eof : .forcedCutoff)
    await close()
    return kept.isEmpty ? nil : kept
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

  /// How this channel stopped, once it has. A channel still open has not
  /// ended, and says so rather than borrowing a word.
  func howItEnded() -> StreamEnding? {
    ending
  }

  /// What one nonblocking read saw: bytes, or an end-of-file, or neither.
  private struct LastRead {
    let bytes: Data?
    let reachedEnd: Bool
  }

  private func readAvailable(maximum: Int) -> LastRead {
    guard maximum > 0 else { return LastRead(bytes: nil, reachedEnd: false) }
    var buffer = [UInt8](repeating: 0, count: maximum)
    while true {
      let count = buffer.withUnsafeMutableBytes {
        Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count)
      }
      if count > 0 {
        return LastRead(bytes: Data(buffer[..<count]), reachedEnd: false)
      }
      if count < 0, errno == EINTR {
        continue
      }
      return LastRead(bytes: nil, reachedEnd: count == 0)
    }
  }

  private func record(_ cause: StreamEnding) {
    ending = ending ?? cause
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
        guard accepted else { return record(.forcedCutoff) }
      } else if count == 0 {
        return record(.eof)
      } else if errno == EINTR {
        continue
      } else if errno == EAGAIN || errno == EWOULDBLOCK {
        guard await readiness.readable(handle.fileDescriptor, as: waiter) == .ready
        else { return record(.forcedCutoff) }
      } else {
        return record(.readFault)
      }
    }
  }
}

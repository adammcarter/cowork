import CoworkContract
import Foundation

public extension FileOutputStore {
  func kernelStreams(
    _ id: DispatchID,
    input: Data,
  ) async throws(OutputStoreFailure) -> KernelStreams {
    try requireNative(id)
    var ledger = try readLedger(id)
    guard ledger.sealedAt == nil else { throw .alreadySealed(id) }
    do {
      let task = directory(id).appendingPathComponent("detached-task")
      try AtomicRecordFile(url: task).write(input, exclusively: true)
      let streams = try KernelStreams(
        input: OutputFile(url: task).open(),
        output: OutputFile(url: file(.stdout, id)).open(writing: true),
        errors: OutputFile(url: file(.stderr, id)).open(writing: true),
      )
      ledger.writer = .kernel
      try writeLedger(ledger, id)
      return streams
    } catch { throw .unwritable(id, "\(error)") }
  }

  func finalize(
    _ id: DispatchID,
    transforming: @Sendable () -> any OutputTransforming,
  ) async throws(OutputStoreFailure) {
    try requireNative(id)
    let ledger = try readLedger(id)
    if ledger.writer == .kernel, ledger.sealedAt == nil {
      do {
        for stream in WorkerStream.allCases {
          try transform(file(stream, id), using: transforming())
        }
      } catch { throw .unwritable(id, "\(error)") }
    }
    try await finalize(id)
  }

  internal func retainKernelStreams(_ id: DispatchID, ledger: inout OutputLedger)
    throws(OutputStoreFailure)
  {
    var remaining = ceilings.liveBytesTotal
    for stream in WorkerStream.allCases {
      let target = file(stream, id)
      let ceiling = min(ceilings.liveBytesPerSource ?? Int.max, remaining ?? Int.max)
      try ledger.drop(trim(target, to: ceiling, id), from: stream, of: id)
      if let budget = remaining {
        remaining = max(0, budget - size(target))
      }
    }
    let task = directory(id).appendingPathComponent("detached-task")
    do {
      try FileManager.default.removeItem(at: task)
    } catch CocoaError.fileNoSuchFile {} catch { throw .unwritable(id, "\(error)") }
  }

  private func transform(_ target: URL, using initial: any OutputTransforming) throws {
    let input = try OutputFile(url: target).open()
    defer { try? input.close() }
    var transform = initial
    try AtomicRecordFile(url: target).write { output in
      while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty {
        try output.write(contentsOf: transform.consume(chunk))
      }
      try output.write(contentsOf: transform.finish())
    }
  }
}

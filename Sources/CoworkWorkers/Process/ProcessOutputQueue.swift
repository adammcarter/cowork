import CoworkContract
import CoworkRecords
import Foundation

/// One MiB of queued output. Each of two pipe readers can additionally hold
/// one 64 KiB chunk. AsyncStream's unfolding initializer pulls directly here;
/// there is no second, unbounded AsyncStream buffer.
actor ProcessOutputQueue: ProcessOutputSending {
  private let capacity = 1024 * 1024
  private var buffered: [ProcessEvent] = []
  private var bytes = 0
  private var pending: [PendingProcessOutput] = []
  private var receivers: [CheckedContinuation<ProcessEvent?, Never>] = []
  private var draining = false
  private var finished = false
  /// Told each time a send has to wait for the consumer: the moment output is
  /// backpressured. Nothing by default.
  private let onWaiting: @Sendable () -> Void

  init(onWaiting: @escaping @Sendable () -> Void = {}) {
    self.onWaiting = onWaiting
  }

  func send(_ data: Data, from stream: WorkerStream) async -> Bool {
    guard !finished else { return false }
    let event = ProcessEvent.output(stream, data)
    if draining || !receivers.isEmpty || bytes + data.count <= capacity {
      enqueue(event)
      return !draining
    }
    return await withCheckedContinuation {
      pending.append(PendingProcessOutput(event: event, continuation: $0))
      onWaiting()
    }
  }

  func next() async -> ProcessEvent? {
    await withTaskCancellationHandler {
      guard !Task.isCancelled else { return nil }
      if !buffered.isEmpty {
        let event = buffered.removeFirst()
        bytes -= Self.size(event)
        admitPending()
        return event
      }
      guard !finished else { return nil }
      return await withCheckedContinuation { receivers.append($0) }
    } onCancel: {
      Task { await self.abandon() }
    }
  }

  /// Called only after both readers have been told to close. Preserve their
  /// already-read chunks and release their sends so shutdown never depends on
  /// a consumer resuming. No reader can fetch another chunk after this point.
  func drainPending() {
    draining = true
    let waiting = pending
    pending = []
    for item in waiting {
      enqueue(item.event)
      item.continuation.resume(returning: false)
    }
  }

  func finish(with ending: ProcessEvent) {
    guard !finished else { return }
    enqueue(ending)
    finished = true
    let waiting = receivers
    receivers = []
    for receiver in waiting {
      receiver.resume(returning: nil)
    }
  }

  private func enqueue(_ event: ProcessEvent) {
    if !receivers.isEmpty {
      receivers.removeFirst().resume(returning: event)
    } else {
      buffered.append(event)
      bytes += Self.size(event)
    }
  }

  private func admitPending() {
    while let first = pending.first, bytes + Self.size(first.event) <= capacity {
      let item = pending.removeFirst()
      enqueue(item.event)
      item.continuation.resume(returning: true)
    }
  }

  private func abandon() {
    finished = true
    buffered = []
    bytes = 0
    let sending = pending
    pending = []
    for item in sending {
      item.continuation.resume(returning: false)
    }
    let waiting = receivers
    receivers = []
    for receiver in waiting {
      receiver.resume(returning: nil)
    }
  }

  private static func size(_ event: ProcessEvent) -> Int {
    if case let .output(_, data) = event {
      return data.count
    }
    return 0
  }
}

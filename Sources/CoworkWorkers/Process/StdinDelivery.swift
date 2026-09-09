import Foundation

/// Holds the feeding task until it has left the pipe, including cancellation.
actor StdinDelivery {
  private let writer: StdinWriter
  private var feeding: Task<Void, Never>?
  private var closing: Task<Void, Never>?

  init(writer: StdinWriter) {
    self.writer = writer
  }

  func start(_ data: Data?, keepOpen: Bool = false) {
    guard feeding == nil, closing == nil else { return }
    feeding = Task { await writer.feed(data, keepOpen: keepOpen) }
  }

  func send(_ frame: ConversationFrame) async throws(InputFailure) {
    try await write(frame.bytes())
  }

  func write(_ bytes: Data) async throws(InputFailure) {
    await feeding?.value
    guard closing == nil else { throw .closed }
    try await writer.write(bytes)
  }

  /// Whether the whole launch task reached the pipe. Asked after the feeding
  /// task has been joined, which the drains do before the ending is published.
  func taskWasTaken() async -> Bool {
    await feeding?.value
    return await writer.taskWasTaken
  }

  func close() async {
    if let closing {
      await closing.value
      return
    }
    let closing = Task {
      feeding?.cancel()
      await writer.close()
      await feeding?.value
      await writer.release()
    }
    self.closing = closing
    await closing.value
  }
}

import Foundation

/// Holds the feeding task until it has left the pipe, including cancellation.
actor StdinDelivery {
  private let writer: StdinWriter
  private var feeding: Task<Void, Never>?
  private var closing: Task<Void, Never>?

  init(writer: StdinWriter) {
    self.writer = writer
  }

  func start(_ data: Data?) {
    guard feeding == nil, closing == nil else { return }
    feeding = Task { await writer.feed(data) }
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

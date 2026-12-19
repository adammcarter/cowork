import CoworkContract
import CoworkTransport

/// Cancellation owns the reply continuation even while storage is suspended.
/// An uncooperative lookup may finish later, but can no longer answer a closed connection.
actor RequestReply {
  private var continuation: CheckedContinuation<SessionAnswer?, Never>?
  private var looking: Task<Void, Never>?
  private var cancelled = false

  func read(_ ask: SessionAsk, through registry: any RegistryAnswering) async -> SessionAnswer? {
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled, !cancelled else { return continuation.resume(returning: nil) }
        self.continuation = continuation
        looking = Task { await finish(registry.answer(ask)) }
      }
    } onCancel: {
      Task { await self.cancel() }
    }
  }

  private func cancel() {
    cancelled = true
    looking?.cancel()
    finish(nil)
  }

  private func finish(_ answer: SessionAnswer?) {
    let pending = continuation
    continuation = nil
    looking = nil
    pending?.resume(returning: answer)
  }
}

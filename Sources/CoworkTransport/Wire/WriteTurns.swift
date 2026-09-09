import Foundation

/// One writer owns its turn across every short write and readiness suspension.
/// Waiting turns contain no encoded frames. Cancellation removes a parked turn.
public actor WriteTurns: Serialising {
  private var busy = false
  private var order: [UUID] = []
  private var queued: [UUID: CheckedContinuation<Bool, Never>] = [:]

  public var waitingCount: Int {
    queued.count
  }

  public init() {}

  public func inOrder(_ work: @escaping @Sendable () async -> WireFault?) async -> WireFault? {
    guard await take() else { return .theWireHasBeenLetGo }
    let said = Task.isCancelled ? WireFault.theWireHasBeenLetGo : await work()
    give()
    return said
  }

  private func take() async -> Bool {
    guard !Task.isCancelled else { return false }
    guard busy else {
      busy = true
      return true
    }
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation {
        order.append(id)
        queued[id] = $0
      }
    } onCancel: {
      Task { await self.cancel(id) }
    }
  }

  private func cancel(_ id: UUID) {
    order.removeAll { $0 == id }
    queued.removeValue(forKey: id)?.resume(returning: false)
  }

  private func give() {
    guard !order.isEmpty else {
      busy = false
      return
    }
    let id = order.removeFirst()
    queued.removeValue(forKey: id)?.resume(returning: true)
  }
}

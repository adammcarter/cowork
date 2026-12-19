import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

public actor MockControlledLaunch: LaunchHandle, Changing {
  public nonisolated let changes = Tally()
  public nonisolated let id: DispatchID
  public nonisolated let cancellation: Suspension
  public private(set) var cancelled = false {
    didSet { changes.add("changed") }
  }

  private var ending: Ending?
  private var waiting: [CheckedContinuation<Ending, Never>] = []

  public init(id: DispatchID, cancellation: Suspension = Suspension(open: true)) {
    self.id = id
    self.cancellation = cancellation
  }

  public func cancel() async {
    await cancellation.wait()
    cancelled = true
    finish()
  }

  public func finish() {
    let result = Ending(state: .cancelled, at: Date(), reason: "controlled ending")
    ending = result
    let pending = waiting
    waiting = []
    for waiter in pending {
      waiter.resume(returning: result)
    }
  }

  public func settled() async -> Ending {
    if let ending {
      return ending
    }
    return await withCheckedContinuation { waiting.append($0) }
  }
}

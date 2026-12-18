import CoworkRecords
import CoworkRegistry

/// Captures a question snapshot, then lets a test publish during the lookup.
public actor MockHeldQuestions: QuestionWatching, Changing {
  public nonisolated let changes = Tally()
  public private(set) var isHolding = false {
    didSet { changes.add("changed") }
  }

  private var outstanding: Question?
  private var held: CheckedContinuation<Void, Never>?
  private var holdNext = true

  public init() {}

  public func question(for _: DispatchID) async -> Question? {
    let snapshot = outstanding
    if holdNext {
      holdNext = false
      isHolding = true
      await withCheckedContinuation { held = $0 }
    }
    return snapshot
  }

  public func publish(_ question: Question) {
    outstanding = question
  }

  public func release() {
    isHolding = false
    held?.resume()
    held = nil
  }
}

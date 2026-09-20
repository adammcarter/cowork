import CoworkRecords
import CoworkWorkers

/// Suspends one identity check so a stop's post-exit group cleanup can be observed.
public actor MockHeldProcessIdentity: ProcessIdentifying {
  public nonisolated let gate = Suspension()
  private let birth: ProcessStartTime
  private let holdAt: Int
  private var calls = 0

  public init(_ birth: ProcessStartTime, holdAt: Int) {
    self.birth = birth
    self.holdAt = holdAt
  }

  public func startTime(of pid: Int32) async -> ProcessStartTime? {
    calls += 1
    if calls == holdAt {
      await gate.wait()
    }
    return birth
  }
}

import CoworkContract
import CoworkRecords
import CoworkWorkers

/// Suspends one identity check so a stop's post-exit group cleanup can be observed.
public actor MockHeldProcessIdentity: ProcessIdentifying {
  public nonisolated let gate = Suspension()
  /// Counts "held" once the check it suspends has begun, so a test can wait.
  private nonisolated let counts = Tally()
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
      counts.add("held")
      await gate.wait()
    }
    return birth
  }

  /// Returns once the held check has begun, or on cancellation.
  public nonisolated func held() async {
    await counts.reach("held", 1)
  }
}

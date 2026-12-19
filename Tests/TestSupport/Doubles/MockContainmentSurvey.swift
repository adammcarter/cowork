import CoworkContract
import CoworkRecords
import CoworkWorkers
import Synchronization

/// Stands in for the survivor survey: answers one verdict and remembers who
/// was asked about, so a test can prove a survey ran, or never did.
public final class MockContainmentSurvey: ContainmentSurveying, Sendable {
  private let verdict: Containment
  private let asked = Mutex<[(DispatchID, ProcessGroup?)]>([])

  public init(answering verdict: Containment = .clean) {
    self.verdict = verdict
  }

  public var surveyed: [DispatchID] {
    asked.withLock { $0.map(\.0) }
  }

  public var groups: [ProcessGroup?] {
    asked.withLock { $0.map(\.1) }
  }

  public func survey(_ id: DispatchID, group: ProcessGroup?) async -> Containment {
    asked.withLock { $0.append((id, group)) }
    return verdict
  }
}

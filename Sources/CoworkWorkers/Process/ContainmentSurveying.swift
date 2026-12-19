import CoworkContract
import CoworkRecords

/// Looks for processes one dispatch started that outlived its ending, and says
/// what can be claimed. The seam a run holds so that `clean` is always earned
/// from something that ran.
public protocol ContainmentSurveying: Sendable {
  /// Run the survey for this dispatch. `group` is the process group its workers
  /// were started in, or nil when no group ownership was ever proven — the mark
  /// alone then decides, and a stranger is never signalled on suspicion.
  func survey(_ id: DispatchID, group: ProcessGroup?) async -> Containment
}

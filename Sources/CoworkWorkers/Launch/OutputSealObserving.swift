import CoworkContract
import CoworkRecords

/// Told once a dispatch's output has been sealed for good.
///
/// It exists so retention runs where WORK HAPPENS rather than on a timer: a
/// timer is a sweep firing beside somebody's live launches, and a records root
/// nobody touches should never expire. The launcher knows when a seal happened
/// and nothing about ages or ceilings; whoever owns the configured retention
/// adopts this and does the sweep.
public protocol OutputSealObserving: Sendable {
  func sealed(_ id: DispatchID) async
}

import Foundation

/// What cowork remembers about one dispatch. The fields that describe the
/// start never change; the ending is written once.
public protocol RecordDescribing: Sendable {
  var id: DispatchID { get }
  /// The backend the dispatch named: a row id, or `row/model`.
  var backend: String { get }
  /// The title written for a person watching a panel.
  var intent: String { get }
  /// Exact private brief. Callers must opt in before projecting this field.
  var task: String? { get }
  var origin: Origin { get }
  var startedAt: Date { get }
  /// The handle the worker's own program uses to continue this work, once known.
  /// The worker process identity, absent in records written before adoption support.
  var pid: Int32? { get }
  /// When a launch was authorised, and nothing yet knows what came of it.
  var launchAuthorisedAt: Date? { get }
  var processStartTime: ProcessStartTime? { get }
  var continuation: String? { get }
  var ending: Ending? { get }
  var completion: Completion? { get }
}

public extension RecordDescribing {
  var task: String? {
    nil
  }

  var launchAuthorisedAt: Date? {
    nil
  }

  /// Read from the evidence and nothing else: an ending if one was written,
  /// otherwise a registered spawn means running, an authorised launch means
  /// nobody knows yet, and a bare record means nothing holds the task.
  /// A legacy record carries no launch evidence, so its window is unproven and
  /// it is never called queued.
  var state: DispatchState {
    if let ending {
      return ending.state
    }
    if pid != nil || id.isLegacy {
      return .running
    }
    return launchAuthorisedAt == nil ? .queued : .launching
  }
}

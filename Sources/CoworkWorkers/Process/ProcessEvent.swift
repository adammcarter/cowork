import CoworkContract
import CoworkRecords
import Foundation

/// What a running process says, as it says it, and how it ended.
public enum ProcessEvent: Equatable, Sendable {
  case output(WorkerStream, Data)
  /// The process ended by itself, with this status.
  case exited(Int32)
  /// The process was ended by a signal, cowork's stop among them.
  case signalled(Int32)
}

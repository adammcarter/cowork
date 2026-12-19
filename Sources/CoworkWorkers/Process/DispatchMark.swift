import CoworkContract
import CoworkRecords

/// What reading a process's exec-time environment mark produced.
///
/// Three cases, because two would lie. "No mark" and "the environment could not
/// be read at all" are different facts: the first clears a process, the second
/// says nothing about it. An unreadable process is one the search may simply
/// not see — never one it has cleared, and never one it signals on suspicion.
public enum DispatchMark: Equatable, Sendable {
  /// The process carries cowork's mark, for this dispatch id.
  case marked(DispatchID)
  /// The environment was read and no mark is in it.
  case unmarked
  /// A scrubbed environment, a refusal, or a process gone mid-read.
  case unreadable
}

import CoworkDaemon
import CoworkRecords

/// What a task id came to: the dispatch its note names, the daemon's refusal
/// (in its own closed words), or no daemon to ask, and why.
enum TaskResolution: Sendable {
  case dispatch(DispatchID)
  case refused(RegistryResult)
  case unreachable(any Error)
}

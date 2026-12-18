/// Where a tool tells the caller its call is still alive, while it waits.
///
/// A report is a claim that something was just checked: a tool sends one only
/// after it has confirmed the thing it waits on is still there, never from a
/// timer alone. A session with no way to reach the caller supplies none.
public protocol ProgressReporting: Sendable {
  func report(_ message: String) async
}

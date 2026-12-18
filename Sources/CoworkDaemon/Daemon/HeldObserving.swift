/// Told each time the work a daemon holds changes, with how many dispatches it
/// now owes an ending to. The daemon itself needs nobody told; a test waits on
/// it rather than polling the count.
public protocol HeldObserving: Sendable {
  func held(_ count: Int)
}

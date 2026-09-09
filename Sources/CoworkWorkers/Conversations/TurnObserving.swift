/// Connects a live session's durable turn boundaries to its caller's waiters.
public protocol TurnObserving: Sendable {
  func noticeTurns(with observer: any TurnNoticing) async
}

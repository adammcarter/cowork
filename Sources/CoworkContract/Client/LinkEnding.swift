/// A connection that can say it has ended, and how.
public protocol LinkEnding: Sendable {
  /// Returns once the connection is gone: the far end hung up, the wire
  /// broke, or this side closed it. Returns at once on one already gone.
  func ended() async -> LinkEnd
}

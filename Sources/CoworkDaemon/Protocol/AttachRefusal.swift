import CoworkTransport

/// Why a connection never became a session. Nothing is said back on any of
/// these: there is nobody left on the other end to say it to.
public enum AttachRefusal: Error, Equatable, CustomStringConvertible {
  case hungUpBeforeSayingWhoItWas
  case saidTooMuchBeforeItsFirstNewline
  /// A first line arrived and it was not a hello. Nothing about this connection
  /// is known, so nothing about it may be assumed: it becomes no session, no
  /// configuration is read for it and nothing is launched.
  case saidSomethingThatIsNotAHello

  public var description: String {
    switch self {
    case .hungUpBeforeSayingWhoItWas:
      "a session connected and left before saying which session it was"
    case .saidTooMuchBeforeItsFirstNewline:
      "a session's opening line never ended"
    case .saidSomethingThatIsNotAHello:
      "a connection's first line was not a session saying who it was"
    }
  }
}

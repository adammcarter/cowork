/// Why a connection never became a session. Nothing is said back on any of
/// these: there is nobody left on the other end to say it to.
public enum AttachRefusal: Error, Equatable, CustomStringConvertible {
  case hungUpBeforeSayingWhoItWas
  case saidTooMuchBeforeItsFirstNewline

  public var description: String {
    switch self {
    case .hungUpBeforeSayingWhoItWas:
      "a session connected and left before saying which session it was"
    case .saidTooMuchBeforeItsFirstNewline:
      "a session's opening line never ended"
    }
  }
}

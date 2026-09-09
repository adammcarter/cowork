/// Why a write did not get out, handed to THE SENDER THAT MADE IT.
///
/// Which sender an error belongs to is the whole point: a connection carries
/// many senders, and one of them learning about another's dead pipe tells it
/// nothing true about its own message.
public enum WireFault: Error, Equatable, CustomStringConvertible {
  /// The far end has gone. An error to this sender, and deliberately not a
  /// signal: a session that quit must never kill a daemon serving six others.
  case theFarEndHasGone
  /// This end was let go before the message was claimed.
  case theWireHasBeenLetGo
  /// The kernel refused, in its own words.
  case theKernelRefused(String)
  case outboundBudgetExceeded(bytes: Int, limit: Int)

  public var description: String {
    switch self {
    case .theFarEndHasGone:
      "the session on the other end of this connection has gone"
    case .theWireHasBeenLetGo:
      "this connection has been let go and carries nothing more"
    case let .outboundBudgetExceeded(bytes, limit):
      "outboundBudgetExceeded: \(bytes) payload bytes exceed the \(limit) byte budget"
    case let .theKernelRefused(reason):
      "cowork could not write to this connection: \(reason)"
    }
  }
}

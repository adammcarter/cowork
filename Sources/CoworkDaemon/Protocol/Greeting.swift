import CoworkFailures
import CoworkRecords
import CoworkTransport

/// WHAT THE DAEMON SAYS BACK, once, before the session's protocol starts.
///
/// Every way admitting a session can go wrong has to have a name a person
/// reads — a records root that is not this daemon's, a build the daemon is not
/// running, a configuration edit that will not load — and none of them can be
/// said in the session's own protocol, because at that point there is no
/// session to say it to. So this is said in plain words, and `plainWords` is
/// what a person sees.
public enum Greeting: Equatable, Sendable, Codable {
  /// Serving, with anything the session should know said plainly, and the work
  /// of its own it will find still running.
  case serving(notes: [String], resuming: [DispatchID])
  /// On its way out and taking no new sessions. Whoever asked waits for it to
  /// finish and then starts the build the user actually installed.
  case retiring(reason: String)
  /// Not served, and why. A session prints this and stops.
  case refused(message: String, status: Int32)
  /// Stopped on purpose. Said to a session already served, after its greeting
  /// and before its connection closes, so the session can tell the end that
  /// follows from a crash: it brings a daemon back only when it is next asked
  /// for something.
  case leaving(reason: String)

  /// One sentence a person can act on. There is no session yet to say anything
  /// structured to, so this is what a refusal IS rather than a rendering of it.
  public var plainWords: String {
    switch self {
    case let .serving(notes, resuming):
      var said = "cowork is serving this session"
      if !resuming.isEmpty {
        said += ", which still has \(resuming.count) dispatch"
          + (resuming.count == 1 ? "" : "es") + " running"
      }
      return ([said + "."] + notes).joined(separator: " ")
    case let .retiring(reason):
      return "cowork is retiring and taking no new sessions: \(reason)."
    case let .refused(message, _):
      return message
    case let .leaving(reason):
      return "cowork is leaving on purpose: \(reason)."
    }
  }

  /// What a shell should exit with, and nothing when the session is served.
  public var exitStatus: Int32? {
    switch self {
    case .serving, .retiring, .leaving: nil
    case let .refused(_, status): status
    }
  }
}

// @use-case:binary.daemon.safe-status-and-stop#greeting-line
public extension Greeting {
  /// Not served because of `failure`, said as its line.
  static func refused(_ failure: any FailureNaming, status: Int32) -> Greeting {
    .refused(message: FailureLine.of(failure), status: status)
  }
}

// @use-case:end binary.daemon.safe-status-and-stop#greeting-line

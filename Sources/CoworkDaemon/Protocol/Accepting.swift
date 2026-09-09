import CoworkTransport

/// Where sessions arrive from.
///
/// The unix socket is the adopter that ships and it is not written yet; until
/// it is, a test hands connections in directly, which is what lets every rule
/// about admitting and serving a session be proved without a socket, a shim or
/// a second process anywhere near it.
public protocol Accepting: Sendable {
  /// Connections as they arrive. Finishes once what the sessions reach has
  /// been let go.
  /// Failure to take the listening address, available after arrivals is requested.
  var refusal: SocketRefusal? { get async }
  /// Counted nonfatal admission refusals, available while acceptance continues.
  var connectionRefusal: SocketRefusal? { get async }
  func arrivals() async -> AsyncStream<any SessionConnection>
  /// Lets go of what the sessions reach, so a successor can take it NOW rather
  /// than when this daemon's longest worker finishes. Before this was
  /// separate from leaving, a retiring daemon held the way in for as long as
  /// its longest worker and refused every session on the machine meanwhile.
  func release() async
}

public extension Accepting {
  var connectionRefusal: SocketRefusal? {
    nil
  }

  var refusal: SocketRefusal? {
    nil
  }
}

import CoworkTransport

/// One session's connection, from the daemon's side.
///
/// Three things in order: the session says who it is, the daemon says whether
/// it is serving that session, and then it is the session's own protocol for as
/// long as it lasts. The middle line exists because every way this can go wrong
/// has to have a name a person reads, and none of them can be said in the
/// session's protocol — at that point there is no session to say it to.
public protocol SessionConnection: Sendable {
  /// Who the session says it is. The daemon has no way to observe any of this
  /// for itself, and that is the whole point. Throws when the session leaves
  /// before saying.
  func hello() async throws(AttachRefusal) -> SessionHello
  /// The daemon's one answer, in plain words, before any protocol starts.
  func say(_ greeting: Greeting) async
  /// What the session asks for while it is attached. Finishes when it hangs up.
  func asks() async -> AsyncStream<SessionAsk>
  /// Lets this end go. A hang-up is not the end of the session's work.
  func reply(_ answer: SessionAnswer) async throws(WireFault)
  /// Says the daemon is leaving on purpose. Said only to a session the daemon
  /// served, and only after its greeting, never in its place.
  func leaving(_ notice: LeavingNotice) async
  func close() async
}

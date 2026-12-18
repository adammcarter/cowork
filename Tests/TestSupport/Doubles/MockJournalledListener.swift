import CoworkTransport

/// Another `Listening`, noting in a journal when the address has been taken
/// and when the way in has been let go, each once it is done.
///
/// A daemon takes its address on a task of its own, so a test that connects
/// the moment it starts one is racing a bind. Waiting for "take" ends that
/// race on the event itself: the address is bound and listening by then, and a
/// connect succeeds whether or not anybody has begun accepting.
public struct MockJournalledListener: Listening {
  public static let took = "take"
  public static let letGone = "letGo"

  private let inner: any Listening
  private let journal: DaemonJournal

  public init(
    over inner: any Listening,
    journal: DaemonJournal,
  ) {
    self.inner = inner
    self.journal = journal
  }

  public var refusal: SocketRefusal? {
    get async {
      await inner.refusal
    }
  }

  public var connectionRefusal: SocketRefusal? {
    get async {
      await inner.connectionRefusal
    }
  }

  public func take(_ address: SocketAddress) async throws(SocketRefusal) {
    try await inner.take(address)
    await journal.note(Self.took)
  }

  public func connections() async -> AsyncStream<any ByteChannel> {
    await inner.connections()
  }

  public func letGo() async {
    await inner.letGo()
    await journal.note(Self.letGone)
  }
}

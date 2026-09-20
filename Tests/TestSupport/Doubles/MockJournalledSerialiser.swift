import CoworkDaemon
import CoworkTransport

/// A `Serialising` that says where each piece of work began and ended.
///
/// The rule it exists to prove is a rule about WHERE: every push and every wait
/// for room happens inside the turn and never outside it. That is not visible
/// in the state of anything afterwards, so the journal is what makes it
/// provable rather than assumed.
public struct MockJournalledSerialiser: Serialising {
  public static let begins = "inOrder.begin"
  public static let ends = "inOrder.end"

  private let inner: any Serialising
  private let journal: WireJournal

  public init(journal: WireJournal, over inner: any Serialising = WriteTurns()) {
    self.journal = journal
    self.inner = inner
  }

  public func inOrder(_ work: @escaping @Sendable () async -> WireFault?) async -> WireFault? {
    let journal = journal
    return await inner.inOrder {
      journal.note(Self.begins)
      defer { journal.note(Self.ends) }
      return await work()
    }
  }
}

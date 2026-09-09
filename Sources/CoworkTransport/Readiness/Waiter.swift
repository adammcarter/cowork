import Synchronization

/// WHO IS WAITING, so that "stop waiting" can be said to the right one.
///
/// A descriptor number is not an identity: closed, it is handed to the next
/// connection, and a wait forgotten by number would forget the new owner's
/// wait too. A waiter is unique for the life of the process, so a forgotten one
/// stays forgotten and a new one is never mistaken for it.
public struct Waiter: Hashable, Sendable {
  private static let next = Atomic<UInt64>(0)

  private let number: UInt64

  public init() {
    number = Self.next.add(1, ordering: .relaxed).newValue
  }
}

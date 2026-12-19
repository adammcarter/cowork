/// What the daemon touched, in the order it touched it.
///
/// Several of the daemon's rules are rules about ORDER — the lock before
/// anything expensive, adoption before any session may attach, every ending
/// durable before any worker is signalled — and order is not visible in the
/// final state of anything. One journal, shared by every fake, is what makes
/// those rules provable rather than assumed.
public actor DaemonJournal {
  public private(set) var entries: [String] = []
  /// Each entry counted, so a test can wait for one to be written.
  private let counts = Tally()

  public init() {}

  public func note(_ what: String) {
    entries.append(what)
    counts.add(what)
  }

  /// Returns once `what` has been noted, or once this task is cancelled.
  public func reached(_ what: String) async {
    await counts.reach(what, 1)
  }

  /// When something first happened, or nothing if it never did.
  public func when(_ what: String) -> Int? {
    entries.firstIndex(of: what)
  }

  /// Whether one thing happened before another. False when either never
  /// happened at all, so a rule cannot pass by nothing occurring.
  public func before(_ first: String, _ second: String) -> Bool {
    guard let earlier = entries.firstIndex(of: first),
          let later = entries.firstIndex(of: second) else { return false }
    return earlier < later
  }

  /// Whether something happened at all.
  public func noted(_ what: String) -> Bool {
    entries.contains(what)
  }
}

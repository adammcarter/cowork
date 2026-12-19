import CoworkContract
import Foundation

/// Which sealed generation goes, and in what order. Kept beside the store
/// rather than inside it: choosing a victim is its own rule, and it is the one
/// that has to survive a seal time nobody can trust.
extension FileOutputStore {
  public func sealedBytes() async throws(OutputStoreFailure) -> Int {
    try total(sealed())
  }

  public func sweepSealed() async throws(OutputStoreFailure) -> [DispatchID] {
    try sweepCandidates(eligible: nil)
  }

  struct Sealed {
    let id: DispatchID
    let at: Date
    /// Whether the seal time is one cowork is willing to choose a victim on.
    let trusted: Bool
    let bytes: Int

    /// Untrusted times sort after every trusted one: cowork does not know when
    /// this was sealed, and will not call it the oldest on a number anybody
    /// could have written. The ceiling still reaches it when it has to.
    static func before(_ left: Sealed, _ right: Sealed) -> Bool {
      (left.trusted ? 0 : 1, left.at, left.id.value)
        < (right.trusted ? 0 : 1, right.at, right.id.value)
    }
  }

  func total(_ entries: [Sealed]) throws(OutputStoreFailure) -> Int {
    var total = 0
    for entry in entries {
      total = try OutputLedger.add(total, entry.bytes, of: entry.id)
    }
    return total
  }

  func sealed() throws(OutputStoreFailure) -> [Sealed] {
    var found: [Sealed] = []
    let now = now()
    for id in try ids() {
      let ledger = try readLedger(id)
      if let at = ledger.sealedAt, let bytes = ledger.sealedBytes, bytes > 0 {
        found.append(Sealed(
          id: id,
          at: at,
          trusted: Self.trusts(at, of: id, now: now),
          bytes: bytes,
        ))
      }
    }
    return found
  }

  /// A seal time is a number in a file, and choosing a victim on one anybody
  /// could have written makes a generation immortal or the first to go for
  /// free. Cowork trusts it only between the id's own minting — which names
  /// the directory and cannot be rewritten by editing the ledger — and now.
  static func trusts(_ at: Date, of id: DispatchID, now: Date) -> Bool {
    at >= (id.mintedAt ?? .distantPast) && at <= now
  }
}

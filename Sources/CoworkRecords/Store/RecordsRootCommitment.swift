import CoworkFiles
import Foundation
import Synchronization

/// The commitment configured values enter a fingerprint under, keyed by the
/// records root's own hidden secret.
///
/// PER RECORDS ROOT, because that is the scope the comparison spans: a
/// predecessor's commitment is written into its record by one process and
/// recomputed by another, hours later, and a key that did not outlive the
/// process would make every follow-up read as a rotation.
///
/// The key is read once and held, because a fingerprint is taken on the launch
/// path and a file read per configured entry would be paid by every dispatch.
public final class RecordsRootCommitment: ValueCommitting {
  private let root: URL?
  private let resolved = Mutex<KeyedCommitment?>(nil)

  public init(root: URL?) {
    self.root = root
  }

  public func commitment(to value: String?, named name: String) -> String {
    keyed().commitment(to: value, named: name)
  }

  private func keyed() -> KeyedCommitment {
    resolved.withLock { held in
      if let held {
        return held
      }
      // A caller with no root, and a root cowork cannot keep a key under, both
      // fall back to this process's own key. That is the conservative failure
      // and not a silent one: commitments stop matching across processes, so a
      // follow-up across a restart is REFUSED with a diff rather than admitted
      // on a comparison nobody could make.
      let commitment = (root.flatMap { try? LedgerSecret(root: $0).read() })
        .map(KeyedCommitment.init) ?? .processWide
      held = commitment
      return commitment
    }
  }
}

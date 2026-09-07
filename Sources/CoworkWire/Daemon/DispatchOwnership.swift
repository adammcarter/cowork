import CoworkRecords
import Foundation

/// Option (a), the draining markers: one kernel-held record claim under the
/// records root. Serving locks are surrendered after the socket closes; these
/// claims stay until the old worker has actually settled or its daemon dies.
/// A successor holding the serving locks skips live claims and adopts abandoned
/// ones. Files alone mean nothing: flock ownership is the marker's authority.
actor DispatchOwnership {
  private let root: String
  private let locking: any Locking
  private var claims: [DispatchID: any LockHolding] = [:]

  init(root: String, locking: any Locking) {
    self.root = root
    self.locking = locking
  }

  func claim(_ id: DispatchID) async throws(LockRefusal) {
    let path = URL(filePath: root).appending(path: ".draining/\(id.value)").path()
    claims[id] = try await locking.takeOwnership(at: path)
  }

  func release(_ id: DispatchID) async {
    let claim = claims.removeValue(forKey: id)
    await claim?.release()
  }

  func releaseAll() async {
    let held = claims
    claims = [:]
    for claim in held.values {
      await claim.release()
    }
  }
}

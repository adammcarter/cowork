/// Approval binds one predecessor and both ends of one configuration transition.
public struct BackendTransition: Sendable, Codable, Equatable, CustomStringConvertible {
  public var description: String {
    "predecessor: \(predecessor.value), predecessor_fingerprint: \(predecessorFingerprint), "
      + "current_fingerprint: \(currentFingerprint)"
  }

  public let predecessor: DispatchID
  public let predecessorFingerprint: String
  public let currentFingerprint: String
  public init(predecessor: DispatchID, predecessorFingerprint: String, currentFingerprint: String) {
    self.predecessor = predecessor
    self.predecessorFingerprint = predecessorFingerprint
    self.currentFingerprint = currentFingerprint
  }
}

import CoworkConfig
import CoworkContract
import CoworkFiles
import CoworkRecords

extension Record {
  /// Everything the fingerprint can settle before a follow-up launches, or a
  /// refusal that carries the diff.
  ///
  /// Answers the transition an acknowledgement was actually SPENT on, or nil
  /// when the row had not moved. An acknowledgement nobody needed buys nothing
  /// and forfeits nothing — the forfeit is for a launch that could only happen
  /// because a person approved a change.
  @discardableResult
  func checkInheritance(
    configuration: (any ConfigurationDescribing)?,
    fingerprints: any BackendFingerprinting,
    acknowledgement: BackendTransition?,
    allowUnproven: Bool,
  ) throws(ConversationFailure) -> BackendTransition? {
    if let facts = launchFacts, facts.provisionedWorkspace != nil,
       let state = ending?.state, facts.teardown?.includes(state) == true
    {
      throw .predecessorTornDown
    }
    guard let configuration else { return nil }
    guard let facts = launchFacts else {
      guard allowUnproven else { throw .unprovenInheritance }
      return nil
    }
    guard !facts.backendFingerprint.isEmpty else { throw .unprovenInheritance }
    // The DIGEST is asked for by name rather than derived from the snapshot: a
    // fingerprinter that states one describes no fields, and deriving the
    // comparison from its empty snapshot would compare something it never said.
    let digest: String
    let current: BackendSnapshot
    do {
      digest = try fingerprints.fingerprint(backend, in: configuration)
      current = try fingerprints.snapshot(backend, in: configuration)
    } catch {
      throw .launchRefused
    }
    guard digest != facts.backendFingerprint else { return nil }
    let transition = BackendTransition(
      predecessor: id,
      predecessorFingerprint: facts.backendFingerprint,
      currentFingerprint: digest,
    )
    guard acknowledgement == transition else {
      // A diff needs BOTH sides measured. A predecessor sealed before snapshots
      // were kept, and a fingerprinter that states a digest rather than
      // measuring one, each leave one side with nothing to compare — and an
      // empty diff beside both fingerprints is the honest answer, where every
      // field "moved" would be an invented one.
      guard let stored = facts.backendSnapshot, !stored.fields.isEmpty, !current.fields.isEmpty
      else { throw .backendChanged(transition, []) }
      throw .backendChanged(transition, stored.differences(to: current))
    }
    return transition
  }
}

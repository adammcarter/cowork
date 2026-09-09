import CoworkConfig
import CoworkRecords

extension Record {
  func checkInheritance(
    configuration: (any ConfigurationDescribing)?,
    fingerprints: any BackendFingerprinting,
    acknowledgement: BackendTransition?,
    allowUnproven: Bool,
  ) throws(ConversationFailure) {
    if let facts = launchFacts, facts.provisionedWorkspace != nil,
       let state = ending?.state, facts.teardown?.includes(state) == true
    {
      throw .predecessorTornDown
    }
    guard let configuration else { return }
    guard let facts = launchFacts else {
      guard allowUnproven else { throw .unprovenInheritance }
      return
    }
    guard !facts.backendFingerprint.isEmpty else { throw .unprovenInheritance }
    let current: String
    do { current = try fingerprints.fingerprint(backend, in: configuration) } catch {
      throw .launchRefused
    }
    if current != facts.backendFingerprint {
      let transition = BackendTransition(
        predecessor: id,
        predecessorFingerprint: facts.backendFingerprint,
        currentFingerprint: current,
      )
      guard acknowledgement == transition else { throw .backendChanged(transition) }
    }
  }
}

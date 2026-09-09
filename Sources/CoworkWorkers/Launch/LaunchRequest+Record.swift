import CoworkConfig
import CoworkRecords
import Foundation

public extension LaunchRequest {
  func admittedRecord(
    backend: String,
    configuration: any ConfigurationDescribing,
    fingerprints: any BackendFingerprinting = backendFingerprinter(),
    endpoint: Bool = false,
  ) throws -> Record {
    try validateChoices(in: configuration, row: endpoint ? "" : backend)
    let digest = try fingerprints.fingerprint(backend, in: configuration)
    let snapshot = try fingerprints.snapshot(backend, in: configuration)
    let request = self
    var record = Record(
      id: request.id,
      backend: endpoint ? backend + "/" + (invocation.model ?? "") : backend,
      intent: request.intent,
      origin: request.origin,
      startedAt: Date(),
      task: request.invocation.task,
      launchFiles: [],
    )
    record.verdictRule = endpoint ? nil : configuration.clis[backend]?.verdict.rawValue
    record.outputRule = endpoint ? nil : configuration.clis[backend]?.output.rawValue
    record.predecessorInheritanceProven = request.predecessorInheritanceProven
    record.tags = request.tags ?? []
    record.launchFacts = LaunchFacts(
      model: request.invocation.model,
      effort: request.invocation.effort,
      workspace: request.invocation.workspace,
      toolServers: request.toolServers.map { StoredToolServer(
        name: $0.name,
        environment: $0.environment,
      ) },
      standingPresent: request.standingText != nil || request.inheritedStandingPresence == true,
      backendFingerprint: digest,
      workers: request.attachment(
        in: configuration,
        cli: endpoint ? nil : configuration.clis[backend],
      ).rawValue,
      attachmentProvenance: request.provenance(in: configuration, row: endpoint ? "" : backend),
      provider: endpoint ? backend : request.provider,
      provisionedWorkspace: request.inheritedWorkspace,
      teardown: request.teardown,
      backendSnapshot: snapshot,
      continuationAttempt: request.continuationAttempt,
      continuationWitness: request.inheritedContinuationWitness ?? .proven,
      role: request.role,
    )
    if request.conversation == .streamJSON {
      var journal = ConversationJournal()
      journal.turn = 1
      journal.phase = .running
      record.conversation = journal
    }
    return record
  }
}

import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation

public extension LaunchRequest {
  func attachment(in configuration: any ConfigurationDescribing, row: String) -> Attachment {
    attachment(in: configuration, cli: configuration.clis[row])
  }

  func attachment(
    in configuration: any ConfigurationDescribing,
    cli: (any CLIDescribing)?,
  ) -> Attachment {
    workers ?? cli?.attachment ?? configuration.general.attachment
  }

  func provenance(
    in configuration: any ConfigurationDescribing,
    row: String,
  ) -> AttachmentProvenance {
    attachmentProvenance ?? (workers != nil || configuration.clis[row]?.attachment != nil
      ? .explicit : .resolvedDefault)
  }

  func validateChoices(in configuration: any ConfigurationDescribing, row: String)
    throws(LaunchRefusal)
  {
    do {
      try validateTags()
    } catch {
      throw .choice(.request(error))
    }
    // The detached refusal guards an EXPLICIT request for a worker that
    // outlives its session; the resolved default (a hang-up leaves work
    // running, the daemon holds it) is not that request. A row holding a
    // credential detaches like any other: its kernel streams are redacted at
    // seal with the secrets the launch resolved (v1 parity, decision 10).
    let explicitlyDetached = attachment(in: configuration, row: row) == .detached
      && provenance(in: configuration, row: row) == .explicit
    if explicitlyDetached, conversation != nil {
      throw .choice(.request(.detachedConversation))
    }
    try approvalPosture(in: configuration, row: row)
    do {
      try teardown?.validate(provisioned: provisionWorkspace == true || inheritedWorkspace != nil)
    } catch {
      throw .choice(.teardown(error))
    }
  }

  /// A row that runs without asking is only ever reached on purpose.
  ///
  /// The row declares what its own arguments buy; the dispatch says whether it
  /// wanted that. Picking a backend by name is not consent, so the two have to
  /// agree before anything is spawned.
  func approvalPosture(
    in configuration: any ConfigurationDescribing, row: String,
  ) throws(LaunchRefusal) {
    guard let declared = configuration.clis[row]?.approval else { return }
    switch (declared, approval) {
    case (.bypass, .bypass), (.auto, nil), (.allowList, nil):
      return
    case (.bypass, _):
      throw .choice(.request(.bypassNotRequested))
    case (_, .bypass):
      // A row cannot provide what it did not declare, and accepting the request
      // would let the caller believe it had.
      throw .choice(.request(.bypassNotDeclared(declared)))
    default:
      return
    }
  }
}

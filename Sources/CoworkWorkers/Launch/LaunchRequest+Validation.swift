import CoworkConfig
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

  func validateTags() throws(LaunchRefusal) {
    var seen: [String] = []
    for tag in tags ?? [] {
      guard tag.utf8.count <= 80 else { throw .invalidChoice("tagTooLong") }
      guard !tag.contains("\u{0}"),
            !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else {
        throw .invalidChoice("blankTag")
      }
      guard !seen.contains(where: { $0.utf8.elementsEqual(tag.utf8) }) else {
        throw .invalidChoice("duplicateTag")
      }
      seen.append(tag)
    }
  }

  func validateChoices(in configuration: any ConfigurationDescribing, row: String)
    throws(LaunchRefusal)
  {
    try validateTags()
    // The two detached refusals guard an EXPLICIT request for a worker that
    // outlives its session; the resolved default (a hang-up leaves work
    // running, the daemon holds it) is not that request.
    let explicitlyDetached = attachment(in: configuration, row: row) == .detached
      && provenance(in: configuration, row: row) == .explicit
    if explicitlyDetached, conversation != nil {
      throw .invalidChoice("detachedConversation")
    }
    if explicitlyDetached {
      let credential = provider.flatMap { configuration.providers[$0]?.credential }
        ?? (provider == nil ? configuration.clis[row]?.credential : nil)
      if credential != nil {
        throw .invalidChoice("detached.credentials")
      }
    }
    try approvalPosture(in: configuration, row: row)
    try teardown?.validate(provisioned: provisionWorkspace == true || inheritedWorkspace != nil)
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
      throw .invalidChoice("approval.bypass_not_requested")
    case (_, .bypass):
      // A row cannot provide what it did not declare, and accepting the request
      // would let the caller believe it had.
      throw .invalidChoice("approval.bypass_not_declared: row declares \(declared.rawValue)")
    default:
      return
    }
  }
}

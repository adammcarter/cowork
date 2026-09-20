//: @use-case:tools.surface2.attachment_provenance
import CoworkConfig
import CoworkRecords
import CoworkRegistry
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("tools.surface2.attachment_provenance")
struct AttachmentProvenanceTests {
  @Test(.soak) func `repeated public surface`() async throws {
    for _ in 0 ..< 3 {
      let result = try await BinaryIdentityJourney.run("attachment")
      #expect(result.contains("binary-identity attachment: green"), "\(result)")
    }
  }

  @Test func `public surface`() async throws {
    let result = try await BinaryIdentityJourney.run("attachment")
    #expect(result.contains("binary-identity attachment: green"), "\(result)")
  }

  @Test(arguments: [CoworkConfig.Attachment.attached, .detached])
  func `explicit row`(_ attachment: CoworkConfig.Attachment) throws {
    var row = LaunchStage.minimalRow()
    row.attachment = attachment
    row.credential = CredentialReference(variable: "KEY")
    let config = MockScriptedConfiguration.oneRow(row)
    let request = LaunchRequest(
      id: DaemonStage.id(91),
      intent: "provenance",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "work"),
    )
    #expect(request.provenance(in: config, row: "c") == .explicit)
    // A credential never costs a row its detachment (decision 10, amended).
    try request.validateChoices(in: config, row: "c")
  }

  @Test func `historical provenance is unrecorded`() throws {
    let bytes = Data(
      #"{"backendFingerprint":"old","workers":"detached","toolServers":[],"standingPresent":false}"#
        .utf8,
    )
    let facts = try JSONDecoder().decode(LaunchFacts.self, from: bytes)
    #expect(facts.attachmentProvenance == nil)
  }
}

//: @use-case:end tools.surface2.attachment_provenance

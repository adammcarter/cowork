import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkToolKit
import CoworkTools
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.a-refusal-carries-the-field-by-field-diff")
struct ARefusalCarriesTheFieldByFieldDiffTests {
  // @use-case:conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.every-field-that-moved-is-in-the-diff-with-both-ends
  @Test func `every field that moved is in the diff with both ends`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor()
    var row = LaunchChoicesStage.row()
    row.executable = "/changed"
    row.resumeArgs = ["--continue", "{resume}"]
    let current = LaunchChoicesStage(row: row).configuration
    let failure = try await Self.refusal(stage, record: record, current: current)
    guard case let .backendChanged(transition, differences) = failure else {
      Issue.record("expected a changed backend refusal, got \(failure)")
      return
    }
    #expect(differences.map(\.field) == ["executable", "resume_args"])
    #expect(differences.first?.before == "/bin/c")
    #expect(differences.first?.after == "/changed")
    #expect(differences.last?.before.contains("--resume") == true)
    #expect(differences.last?.after.contains("--continue") == true)
    #expect(transition.predecessor == record.id)
    #expect(transition.predecessorFingerprint != transition.currentFingerprint)
  }

  // @use-case:end conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.every-field-that-moved-is-in-the-diff-with-both-ends

  // @use-case:conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.the-refusal-names-the-way-through-and-ranks-nothing
  @Test func `the refusal names the way through and ranks nothing`() async throws {
    let transition = try BackendTransition(
      predecessor: #require(DispatchID(ToolsRig.id)),
      predecessorFingerprint: "cw-fp-old",
      currentFingerprint: "cw-fp-new",
    )
    let differences = [
      BackendDifference(field: "executable", before: "/bin/c", after: "/changed"),
      BackendDifference(field: "credential.KEY", before: "committed", after: "moved"),
    ]
    let message = try await Self.rendered(.backendChanged(transition, differences))
    #expect(message.contains("executable"))
    #expect(message.contains("/bin/c"))
    #expect(message.contains("/changed"))
    #expect(message.contains("credential.KEY"))
    #expect(message.contains("cw-fp-old"))
    #expect(message.contains("cw-fp-new"))
    #expect(message.contains("acknowledge_changed_backend"))
    #expect(message.contains(ToolsRig.id))
    for judgement in ["safe", "harmless", "recommend", "minor", "probably"] {
      #expect(!message.lowercased().contains(judgement), "the refusal ranked with '\(judgement)'")
    }
  }

  // @use-case:end conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.the-refusal-names-the-way-through-and-ranks-nothing

  // @use-case:conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.a-predecessor-sealed-before-snapshots-refuses-with-an-empty-diff
  @Test func `a predecessor sealed before snapshots refuses with an empty diff`() async throws {
    let stage = LaunchChoicesStage()
    var record = Record(
      id: RecordStage.mint(seed: 5),
      backend: "c",
      intent: "Old",
      origin: Origin(session: "s"),
      startedAt: Date(),
      continuation: "handle",
      ending: Ending(state: .succeeded, at: Date()),
    )
    record.launchFacts = try LaunchFacts(
      backendFingerprint: backendFingerprinter().fingerprint("c", in: stage.configuration),
      workers: "attached",
    )
    try await stage.records.create(record)
    var row = LaunchChoicesStage.row()
    row.executable = "/changed"
    let failure = try await Self.refusal(
      stage,
      record: record,
      current: LaunchChoicesStage(row: row).configuration,
    )
    guard case let .backendChanged(transition, differences) = failure else {
      Issue.record("expected a changed backend refusal, got \(failure)")
      return
    }
    #expect(differences.isEmpty)
    #expect(!transition.predecessorFingerprint.isEmpty)
    #expect(!transition.currentFingerprint.isEmpty)
  }
  // @use-case:end conversations.followup.a-refusal-carries-the-field-by-field-diff#unit-tests.a-predecessor-sealed-before-snapshots-refuses-with-an-empty-diff
}

private extension ARefusalCarriesTheFieldByFieldDiffTests {
  static func refusal(
    _ stage: LaunchChoicesStage,
    record: Record,
    current: any ConfigurationDescribing,
  ) async throws -> ConversationFailure {
    do {
      _ = try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 2),
        configuration: current,
      )
    } catch { return error }
    Issue.record("the follow-up was admitted across a changed backend")
    return .invalidInput
  }

  static func rendered(_ failure: ConversationFailure) async throws -> String {
    let daemon = MemoryToolDaemon()
    if case let .backendChanged(transition, moved) = failure {
      await daemon.setResult(.backendChanged(transition, moved))
    } else {
      await daemon.setResult(.failed(failure.said))
    }
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_resume" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Next",
      "intent": "Next",
    ])
    return try String(decoding: result.value.bytes(), as: UTF8.self)
  }
}

import CoworkConfig
import CoworkContract
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("conversations.followup.changed-backend-requires-exact-acknowledgement")
struct ChangedBackendRequiresExactAcknowledgementTests {
  // @use-case:conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.exact-transition
  @Test func `exact transition`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor()
    var row = LaunchChoicesStage.row()
    row.executable = "/changed"
    let current = LaunchChoicesStage(row: row).configuration
    let before = try #require(record.launchFacts?.backendFingerprint)
    let now = try backendFingerprinter().fingerprint("c", in: current)
    let transition = BackendTransition(
      predecessor: record.id,
      predecessorFingerprint: before,
      currentFingerprint: now,
    )
    await #expect {
      try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 2),
        configuration: current,
      )
    } throws: { Self.refusing(transition, $0) }
    let next = try await stage.records.followUp(
      record.id,
      request: stage.request(seed: 2, acknowledgement: transition),
      configuration: current,
    )
    #expect(next.request.invocation.resume == "handle")
    let stale = BackendTransition(
      predecessor: record.id,
      predecessorFingerprint: before,
      currentFingerprint: "stale",
    )
    await #expect {
      try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 3, acknowledgement: stale),
        configuration: current,
      )
    } throws: { Self.refusing(transition, $0) }
  }

  // @use-case:end conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.exact-transition

  // @use-case:conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.canonical-and-complete
  @Test func `canonical and complete`() throws {
    var first = LaunchChoicesStage.row()
    first.environment = ["A": "secret", "B": "second"]
    var second = first
    second.environment = ["B": "second", "A": "secret"]
    let service = backendFingerprinter()
    let a = try service.fingerprint("c", in: LaunchChoicesStage(row: first).configuration)
    #expect(try a == (service.fingerprint("c", in: LaunchChoicesStage(row: second).configuration)))
    #expect(!a.contains("secret"))
    second.isolation = Isolation(variable: "HOME", seed: "/seed")
    #expect(try a != (service.fingerprint("c", in: LaunchChoicesStage(row: second).configuration)))
  }

  // @use-case:end conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.canonical-and-complete

  // @use-case:conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.cross-predecessor-acknowledgement-refuses
  @Test func `cross predecessor acknowledgement refuses`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor()
    let before = try #require(record.launchFacts?.backendFingerprint)
    let other = BackendTransition(
      predecessor: RecordStage.mint(seed: 99),
      predecessorFingerprint: before,
      currentFingerprint: "new",
    )
    let exact = BackendTransition(
      predecessor: record.id,
      predecessorFingerprint: before,
      currentFingerprint: "new",
    )
    await #expect {
      try await stage.records.followUp(
        record.id,
        request: stage.request(seed: 2, acknowledgement: other),
        configuration: stage.configuration,
        fingerprints: MockStatedBackendFingerprint("new"),
      )
    } throws: { Self.refusing(exact, $0) }
  }

  // @use-case:end conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.cross-predecessor-acknowledgement-refuses

  // @use-case:conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.resume-tool-passes-exact-acknowledgement
  @Test func `resume tool passes exact acknowledgement`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.followedUp(ToolsRig.record.id))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_resume" })
    let result = await tool.call(arguments: [
      "id": .string(ToolsRig.id),
      "task": "Next",
      "intent": "Next",
      "model": "new",
      "tool_servers": [],
      "workspace": .null,
      "acknowledge_changed_backend": [
        "predecessor": .string(ToolsRig.id),
        "predecessor_fingerprint": "old",
        "current_fingerprint": "new",
      ],
    ])
    #expect(result.value["isError"] == false)
    guard case let .followUp(_, _, request) = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing resume")
      return
    }
    #expect(request.acknowledgeChangedBackend == BackendTransition(
      predecessor: ToolsRig.record.id,
      predecessorFingerprint: "old",
      currentFingerprint: "new",
    ))
    #expect(request.requireProvenInheritance == true)
    #expect(request.invocation.model == "new")
    #expect(request.toolServersSpecified == true)
    #expect(request.workspaceSpecified == true)
  }
  // @use-case:end conversations.followup.changed-backend-requires-exact-acknowledgement#unit-tests.resume-tool-passes-exact-acknowledgement
}

private extension ChangedBackendRequiresExactAcknowledgementTests {
  /// The transition an acknowledgement must name, whatever diff rides beside it
  /// — the diff is `conversations.followup.a_refusal_carries_the_field_by_field_diff`'s
  /// to prove.
  static func refusing(_ transition: BackendTransition, _ error: any Error) -> Bool {
    guard case let .backendChanged(seen, _) = error as? ConversationFailure else { return false }
    return seen == transition
  }
}

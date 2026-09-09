//: @use-case:workers.drivers.detached_refuses_resolved_credentials
import CoworkConfig
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.drivers.detached_refuses_resolved_credentials")
struct DetachedRefusesResolvedCredentialsTests {
  @Test func `detached credential refused`() async throws {
    var row = LaunchStage.minimalRow()
    row.credential = CredentialReference(variable: "KEY")
    row.attachment = .detached
    let stage = LaunchStage(row: row, shell: ["KEY": "secret-for-test"])
    do {
      let handle = try await stage.launch()
      _ = try await handle.settled()
      Issue.record("detached worker received a cowork credential")
    } catch { #expect(String(describing: error).contains("detached.credentials")) }
    #expect(await stage.spawner.specs.isEmpty)
  }

  @Test func `detached without credential runs`() async throws {
    var row = LaunchStage.minimalRow()
    row.attachment = .detached
    let stage = LaunchStage(row: row)
    #expect(try await stage.launch().settled().state == .succeeded)
  }

  @Test func `detached interactive refused`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [])
    row.attachment = .detached
    let stage = LaunchStage(row: row)
    await #expect(throws: LaunchRefusal.invalidChoice("detachedConversation")) {
      try await stage.launch(LaunchRequest(
        id: stage.id,
        intent: "detached",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(task: "task"),
        conversation: .streamJSON,
      ))
    }
  }

  @Test func `fronted provider credential is refused`() async throws {
    var row = LaunchStage.minimalRow()
    row.attachment = .detached
    row.providers = ["p"]
    let stage = LaunchStage(
      row: row,
      providers: [
        "p": Provider(
          kind: .openAICompatible,
          baseURL: "https://unused.invalid",
          credential: CredentialReference(variable: "KEY"),
        ),
      ],
      shell: ["KEY": "credential-for-test"],
    )
    await #expect(throws: LaunchRefusal.invalidChoice("detached.credentials")) {
      try await stage.launch(stage.request(provider: "p"))
    }
    #expect(await stage.spawner.specs.isEmpty)
  }
}

//: @use-case:end workers.drivers.detached_refuses_resolved_credentials

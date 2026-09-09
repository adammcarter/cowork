//: @use-case:workers.workspace.teardown_declarations_are_validated
import CoworkConfig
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

@Suite("workers.workspace.teardown_declarations_are_validated")
struct TeardownDeclarationsAreValidatedTests {
  @Test(arguments: [
    TeardownPolicy(command: []),
    TeardownPolicy(command: ["relative"]),
    TeardownPolicy(command: ["/bin/echo", "x{workspace}"]),
    TeardownPolicy(command: ["/bin/echo", "\u{0}"]),
    TeardownPolicy(command: ["/bin/true"], on: []),
    TeardownPolicy(command: ["/bin/true"], on: ["failed"]),
    TeardownPolicy(command: ["/bin/true"], on: ["succeeded", "succeeded"]),
    TeardownPolicy(command: ["/bin/true"], on: ["succeeded", "running"]),
    TeardownPolicy(command: ["/bin/true"], on: ["succeeded", "unknown"]),
  ]) func invalid(policy: TeardownPolicy) async throws {
    let stage = LaunchChoicesStage()
    await #expect(throws: LaunchRefusal.self) { try await stage.launch(
      provision: true,
      teardown: policy,
    ) }
    #expect(await stage.spawner.specs.isEmpty)
    #expect(await stage.workspaces.created.isEmpty)
  }

  @Test func `needs provisioning`() async throws {
    let stage = LaunchChoicesStage()
    await #expect(throws: LaunchRefusal.self) {
      try await stage.launch(teardown: TeardownPolicy(command: ["/bin/true"]))
    }
  }

  @Test func `legacy terminal vocabulary`() throws {
    let policy = TeardownPolicy(
      command: ["/bin/echo", "{workspace}"],
      on: ["succeeded", "failed", "cancelled", "needs_input", "blocked", "timed_out"],
    )
    try policy.validate(provisioned: true)
    #expect(policy.includes(.succeeded))
  }
}

//: @use-case:end workers.workspace.teardown_declarations_are_validated

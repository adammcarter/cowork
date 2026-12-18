import CoworkBackends
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.prove.prove-never-invents-evidence")
struct ProveNeverInventsEvidenceTests {
  // @use-case:tools.prove.prove-never-invents-evidence#unit-tests.requires-backend
  @Test func `requires backend`() async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_prove" })
    #expect(await tool.call(arguments: [:]).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
    await daemon.setResult(.failed(BackendFailure.proofUnavailable.said))
    #expect(await tool.call(arguments: ["backend": "cli"]).value["isError"] == true)
    guard case .backendProve = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing proof ask")
      return
    }
  }

  // @use-case:end tools.prove.prove-never-invents-evidence#unit-tests.requires-backend

  // @use-case:tools.prove.prove-never-invents-evidence#unit-tests.real-proof-is-not-invented
  @Test func `real proof is not invented`() async throws {
    let rig = try await WriteToolsRig.open()
    let result = try await rig.client.call(.backendProve(request: "prove", backend: "c"))
    guard case let .failed(said) = result else { Issue.record("invented proof")
      await rig.close()
      return
    }
    #expect(said.word == .fault("backend.proof_unavailable"))
    await rig.close()
  }
  // @use-case:end tools.prove.prove-never-invents-evidence#unit-tests.real-proof-is-not-invented
}

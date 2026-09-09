import CoworkDaemon

//: @use-case:tools.prove.prove_never_invents_evidence
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.prove.prove_never_invents_evidence")
struct ProveNeverInventsEvidenceTests {
  @Test func `requires backend`() async throws {
    let daemon = MemoryToolDaemon()
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_prove" })
    #expect(await tool.call(arguments: [:]).value["isError"] == true)
    #expect(await daemon.recordedAsks.isEmpty)
    await daemon.setResult(.unavailable("backend.proof_unavailable"))
    #expect(await tool.call(arguments: ["backend": "cli"]).value["isError"] == true)
    guard case .backendProve = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing proof ask")
      return
    }
  }

  @Test func `real proof is not invented`() async throws {
    let rig = try await WriteToolsRig.open()
    let result = try await rig.client.call(.backendProve(request: "prove", backend: "c"))
    guard case let .unavailable(message) = result else { Issue.record("invented proof")
      await rig.close()
      return
    }
    #expect(message.contains("proof_unavailable"))
    await rig.close()
  }
}

//: @use-case:end tools.prove.prove_never_invents_evidence

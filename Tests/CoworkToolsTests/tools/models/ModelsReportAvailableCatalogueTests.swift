import CoworkBackends
import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("tools.models.models-report-available-catalogue")
struct ModelsReportAvailableCatalogueTests {
  // @use-case:tools.models.models-report-available-catalogue#unit-tests.asks-daemon
  @Test func `asks daemon`() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.failed(BackendFailure.modelsUnavailable.said))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "backend_models" })
    let result = await tool.call(arguments: ["backend": "cli"])
    #expect(result.value["isError"] == true)
    #expect(result.value["content"][0]["text"].string?.contains("models_unavailable") == true)
    guard case .backendModels = try #require(await daemon.recordedAsks.last)
    else { Issue.record("missing models ask")
      return
    }
  }

  // @use-case:end tools.models.models-report-available-catalogue#unit-tests.asks-daemon

  // @use-case:tools.models.models-report-available-catalogue#unit-tests.real-unavailable-is-explicit
  @Test func `real unavailable is explicit`() async throws {
    let rig = try await WriteToolsRig.open()
    let result = try await rig.client.call(.backendModels(request: "models", backend: "c"))
    guard case let .failed(said) = result else { Issue.record("invented models")
      await rig.close()
      return
    }
    #expect(said.word == .fault("backend.models_unavailable"))
    await rig.close()
  }
  // @use-case:end tools.models.models-report-available-catalogue#unit-tests.real-unavailable-is-explicit
}

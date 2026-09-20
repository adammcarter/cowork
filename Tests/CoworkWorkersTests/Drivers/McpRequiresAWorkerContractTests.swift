//: @use-case:conversations.drivers.mcp_requires_a_worker_contract
import CoworkConfig
import CoworkWorkers
import Testing
import TestSupport

@Suite("conversations.drivers.mcp_requires_a_worker_contract")
struct McpRequiresAWorkerContractTests {
  @Test(arguments: [
    nil,
    "mcp",
    "retained-stdin",
  ])
  func `selection refuses by name without spawning`(_ driver: String?) async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .mcp, args: [], driver: driver)
    #expect(sessionWarnings(row).contains { $0.contains("unsupported_driver: mcp") })
    let spawner = MockSpawner()
    let rig = SessionDriverRig(row: row, spawner: spawner)
    do {
      _ = try await rig.launch()
      Issue.record("MCP worker accepted without a turn contract")
    } catch { #expect(String(describing: error).contains("mcp")) }
    #expect(await spawner.specs.isEmpty)
  }

  @Test(arguments: [false, true])
  func `metadata loads while explicit mcp driver refuses`(_ explicit: Bool) throws {
    let doc = try TOMLDocumentReader().read("""
    schema = 1
    [cli.worker]
    approval = "auto"
    executable = "/bin/cat"
    args = []
    task_delivery = "stdin_raw"
    output = "raw"
    verdict = "exit_code"
    [cli.worker.session]
    protocol = "mcp"
    \(explicit ? "driver = \"mcp\"" : "")
    """)
    if !explicit {
      guard case let .loaded(config) = V1Loader().load(doc), let row = config.clis["worker"] else {
        Issue.record("Protocol metadata refused")
        return
      }
      #expect(sessionWarnings(row).contains { $0.contains("unsupported_driver: mcp") })
      return
    }
    guard case let .refused(faults) = V1Loader().load(doc) else {
      Issue.record("MCP accepted")
      return
    }
    #expect(faults.contains { $0.path.contains("mcp") && $0.message.contains("unsupported") })
  }
}

//: @use-case:end conversations.drivers.mcp_requires_a_worker_contract

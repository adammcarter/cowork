import CoworkConfig
import CoworkWorkers
import Testing
import TestSupport

@Suite("conversations.drivers.mcp-requires-a-worker-contract", .timeLimit(.minutes(1)))
struct McpRequiresAWorkerContractTests {
  // @use-case:conversations.drivers.mcp-requires-a-worker-contract#unit-tests.selection-refuses-by-name-without-spawning
  @Test(arguments: [
    nil,
    "mcp",
    "retained-stdin",
  ])
  func `selection refuses by name without spawning`(_ driver: String?) async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .mcp, args: [], driver: driver)
    #expect(sessionWarnings(row)
      .contains { $0.word.text == "interactive.unsupported_driver" && $0.driver == "mcp" })
    let spawner = MockSpawner()
    let rig = SessionDriverRig(row: row, spawner: spawner)
    do {
      _ = try await rig.launch()
      Issue.record("MCP worker accepted without a turn contract")
    } catch { #expect(String(describing: error).contains("mcp")) }
    #expect(await spawner.specs.isEmpty)
  }

  // @use-case:end conversations.drivers.mcp-requires-a-worker-contract#unit-tests.selection-refuses-by-name-without-spawning

  // @use-case:conversations.drivers.mcp-requires-a-worker-contract#unit-tests.metadata-loads-while-explicit-mcp-driver-refuses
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
      #expect(sessionWarnings(row)
        .contains { $0.word.text == "interactive.unsupported_driver" && $0.driver == "mcp" })
      return
    }
    guard case let .refused(faults) = V1Loader().load(doc) else {
      Issue.record("MCP accepted")
      return
    }
    #expect(faults.contains { $0.path.contains("mcp") && $0.message.contains("unsupported") })
  }
  // @use-case:end conversations.drivers.mcp-requires-a-worker-contract#unit-tests.metadata-loads-while-explicit-mcp-driver-refuses
}

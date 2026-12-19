import CoworkBackends
import CoworkConfig
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.discovery-evidence")
struct DiscoveryEvidenceTests {
  // @use-case:backends.parity.discovery-evidence#unit-tests.implemented-session-is-not-inert
  @Test func `implemented session is not inert`() {
    var row = BackendFixtures.cli()
    row.session = Session(protocolName: .streamJSON, args: [], driver: "retained-stdin")
    #expect(sessionWarnings(row).isEmpty)
  }

  // @use-case:end backends.parity.discovery-evidence#unit-tests.implemented-session-is-not-inert

  // @use-case:backends.parity.discovery-evidence#unit-tests.file-handover-and-missing-executable
  @Test func `file handover and missing executable`() {
    var row = BackendFixtures.cli()
    row.mcpFile = ".harness/mcp.json"
    row.mcpFileFormat = .mcpServersJSON
    #expect(row.supportsToolServers)
    row.executable = "/not/a/real/executable"
    let evidence = backendAvailability(row)
    #expect(!evidence.available)
    #expect(evidence.evidence == "executable_missing")
    row.executable = "/bin/sh"
    #expect(backendAvailability(row).available)
  }

  // @use-case:end backends.parity.discovery-evidence#unit-tests.file-handover-and-missing-executable
}

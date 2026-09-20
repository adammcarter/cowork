//: @use-case:backends.parity.discovery_evidence
import CoworkBackends
import CoworkConfig
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("backends.parity.discovery_evidence")
struct DiscoveryEvidenceTests {
  @Test func `implemented session is not inert`() {
    var row = BackendFixtures.cli()
    row.session = Session(protocolName: .streamJSON, args: [], driver: "retained-stdin")
    #expect(sessionWarnings(row).isEmpty)
  }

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

  @Test func `selected catalogue cannot name masked models`() async throws {
    let config = Configuration(
      schemaVersion: 1,
      general: General(attachment: .attached),
      providers: BackendFixtures.provider().providers,
      profiles: ["safe": Profile(models: ["p/allowed"])],
    )
    let selected = try ProjectSelection().apply(["profiles": .array([.string("safe")])], to: config)
    let http = MockCatalogueHTTP { _ in CatalogueHTTPReply(
      status: 200,
      body: Data(#"{"data":[{"id":"allowed"},{"id":"hidden"}]}"#.utf8),
    ) }
    let rows = try await BackendFixtures.service(http: http).models(selected, backend: "p")
    #expect(rows.first?.models.map(\.id) == ["allowed"])
  }
}

//: @use-case:end backends.parity.discovery_evidence

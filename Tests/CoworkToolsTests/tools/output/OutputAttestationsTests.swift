import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import Foundation
import Testing
import TestSupport

@Suite("tools.output.output-attestations")
struct OutputAttestationsTests {
  // @use-case:tools.output.output-attestations#unit-tests.fields
  @Test func fields() async throws {
    let daemon = MemoryToolDaemon()
    await daemon.setResult(.output(OutputPage(
      bytes: Data(),
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: true,
      redactions: 4,
      generation: "seal",
      flushed: true,
      endCause: "cancelled",
    )))
    let tool = try #require(writeTools(daemon: daemon, session: "s")
      .first { $0.name == "dispatch_output" })
    let result = await tool.call(arguments: ["id": .string(ToolsRig.id), "source": "stdout"])
    let fields = result.value["structuredContent"]
    #expect(fields["generation"] == "seal")
    #expect(fields["redactions"] == 4)
    #expect(fields["flushed"] == true)
    #expect(fields["end-cause"] == "cancelled")
  }
  // @use-case:end tools.output.output-attestations#unit-tests.fields
}

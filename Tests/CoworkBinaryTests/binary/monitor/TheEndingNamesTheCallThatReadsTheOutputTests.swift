import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.the-ending-names-the-call-that-reads-the-output")
struct TheEndingNamesTheCallThatReadsTheOutputTests {
  // @use-case:binary.monitor.the-ending-names-the-call-that-reads-the-output#unit-tests.the-ending-names-the-served-call-that-reads-the-transcript
  @Test(arguments: [true, false], ["none", "state", "output", "mirror", "state,output,mirror"])
  func `the ending names the served call that reads the transcript`(
    json: Bool,
    include: String,
  ) async throws {
    let source = MockMonitor([[Self.settled]])
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [Self.settled.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: include, json: json),
    )
    let ending = try #require(await Self.events(source.lines).first { $0["event"] == "ending" })
    #expect(ending["reads-output"] == "dispatch_output")
    let call = try #require(ending["reads-output-call"].string)
    let parsed = try JSONDecoder().decode(JSON.self, from: Data(call.utf8))
    #expect(parsed["tool"] == "dispatch_output")
    #expect(parsed["arguments"]["id"] == .string(Self.settled.id.value))
    #expect(parsed["arguments"]["source"] == "stdout")
    // The directive rides inside the ending's own framed line, so nothing a
    // worker wrote can produce one.
    #expect(!call.contains("\n"))
  }

  // @use-case:end binary.monitor.the-ending-names-the-call-that-reads-the-output#unit-tests.the-ending-names-the-served-call-that-reads-the-transcript

  // @use-case:binary.monitor.the-ending-names-the-call-that-reads-the-output#unit-tests.no-shell-command-is-minted-for-a-tool-this-build-serves-only-over-mcp
  @Test(arguments: [true, false])
  func `no shell command is minted for a tool this build serves only over MCP`(
    json: Bool,
  ) async throws {
    let source = MockMonitor([[Self.settled]])
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [Self.settled.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "state,output,mirror", json: json),
    )
    let said = await source.lines.joined(separator: "\n")
    let served = binaryTools(daemon: MemoryToolDaemon(), session: "s", worker: nil).map(\.name)
    #expect(served.contains("dispatch_output"))
    for tool in served {
      #expect(!said.contains("cowork " + tool), "the monitor minted a shell command for \(tool)")
    }
  }
  // @use-case:end binary.monitor.the-ending-names-the-call-that-reads-the-output#unit-tests.no-shell-command-is-minted-for-a-tool-this-build-serves-only-over-mcp
}

private extension TheEndingNamesTheCallThatReadsTheOutputTests {
  static var settled: Record {
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1), exitStatus: 0)
    record.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    return record
  }

  static func events(_ lines: [String]) -> [JSON] {
    lines.compactMap {
      let prefix = "monitor: "
      let text = $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0
      return try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }
  }
}

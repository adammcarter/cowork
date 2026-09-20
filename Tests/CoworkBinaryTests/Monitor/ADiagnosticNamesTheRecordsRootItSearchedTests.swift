//: @use-case:binary.monitor.a_diagnostic_names_the_records_root_it_searched
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.a_diagnostic_names_the_records_root_it_searched")
struct ADiagnosticNamesTheRecordsRootItSearchedTests {
  @Test(arguments: [true, false])
  func `a token that will not resolve names the token and the root, then exits 66`(
    json: Bool,
  ) async throws {
    let source = MockMonitor([], recordsRoot: "/roots/one")
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: ["d_00000000000000000000000009"],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: json),
    )
    #expect(status == 66)
    let lines = await source.lines
    #expect(!lines.isEmpty)
    let fault = try #require(Self.events(lines).first { $0["fault"] == "unresolvable-token" })
    #expect(fault["token"] == "d_00000000000000000000000009")
    #expect(fault["records"] == "/roots/one")
  }

  @Test func `the token and the root are framed values, never lines of coworks own`() async throws {
    let source = MockMonitor([], recordsRoot: "/roots/\"quoted\"\nsecond")
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: ["tok\nen"],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    let lines = await source.lines
    // Every line still parses whole: neither the caller's token nor the root
    // could end a line and start one of cowork's.
    #expect(Self.events(lines).count == lines.count)
    let fault = try #require(Self.events(lines).first { $0["fault"] == "unresolvable-token" })
    #expect(fault["token"] == "tok\nen")
    #expect(fault["records"] == "/roots/\"quoted\"\nsecond")
  }

  @Test func `a real root that holds nothing is named as searched`() async throws {
    let root = try TemporaryRoot()
    let sink = MockMonitor([])
    let status = try await RecordMonitor(
      source: localMonitorSource(root: root.url),
      output: sink,
    ).run(
      tokens: ["d_00000000000000000000000009"],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    #expect(status == 66)
    let fault = try #require(
      await Self.events(sink.lines).first { $0["fault"] == "unresolvable-token" },
    )
    #expect(fault["records"] == .string(root.url.path))
  }

  @Test func `a token that resolves earns no such diagnostic`() async throws {
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1), exitStatus: 0)
    record.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    let source = MockMonitor([[record]], recordsRoot: "/roots/one")
    #expect(try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    ) == 0)
    #expect(await Self.events(source.lines).allSatisfy { $0["fault"] != "unresolvable-token" })
  }
}

private extension ADiagnosticNamesTheRecordsRootItSearchedTests {
  static func events(_ lines: [String]) -> [JSON] {
    lines.compactMap {
      let prefix = "monitor: "
      let text = $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0
      return try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }
  }
}

//: @use-case:end binary.monitor.a_diagnostic_names_the_records_root_it_searched

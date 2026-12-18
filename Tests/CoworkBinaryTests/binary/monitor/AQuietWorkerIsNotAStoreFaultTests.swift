import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.a-quiet-worker-is-not-a-store-fault")
struct AQuietWorkerIsNotAStoreFaultTests {
  // @use-case:binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.a-worker-that-has-written-nothing-is-said-to-be-normal
  @Test func `a worker that has written nothing is said to be normal`() async throws {
    let source = MockMonitor([[Self.running]])
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: [Self.running.id.value],
      session: nil,
      bound: 0,
      every: 1,
      rendering: MonitorRendering(include: "output", json: true),
    )
    #expect(status == 75)
    let events = try await Self.events(source)
    let quiet = try #require(events.first { $0["event"] == "no-output-yet" })
    #expect(quiet["detail"].string?.contains("written nothing on either channel") == true)
    #expect(events.allSatisfy { $0["event"] != "store-fault" })
    #expect(Self.channels(events) == ["stderr", "stdout"])
    Self.noWordAboutTheWorkerGoingQuiet(events)
  }

  // @use-case:end binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.a-worker-that-has-written-nothing-is-said-to-be-normal

  // @use-case:binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.the-real-store-reports-a-worker-that-has-written-nothing-and-no-fault
  @Test func `the real store reports a worker that has written nothing, and no fault`(
  ) async throws {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    try await FileOutputStore(root: root.url).create(record.id)
    let sink = MockMonitor([])
    let status = try await RecordMonitor(
      source: localMonitorSource(root: root.url),
      output: sink,
    ).run(
      tokens: [record.id.value],
      session: nil,
      bound: 0,
      every: 1,
      rendering: MonitorRendering(include: "output", json: true),
    )
    #expect(status == 75)
    let events = try await Self.events(sink)
    #expect(events.contains { $0["event"] == "no-output-yet" })
    #expect(events.allSatisfy { $0["event"] != "store-fault" })
    Self.noWordAboutTheWorkerGoingQuiet(events)
  }

  // @use-case:end binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.the-real-store-reports-a-worker-that-has-written-nothing-and-no-fault

  // @use-case:binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.a-transcript-cowork-cannot-read-is-said-to-be-coworks-own-fault
  @Test func `a transcript cowork cannot read is said to be coworks own fault`() async throws {
    let source = MockMonitor([[Self.running], [Self.settled]])
    await source.breakReads(of: .stdout)
    await source.wrote(4, to: .stderr)
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: [Self.running.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "output", json: true),
    )
    #expect(status == 0)
    let events = try await Self.events(source)
    let fault = try #require(events.first { $0["event"] == "store-fault" })
    #expect(fault["source"] == "stdout")
    #expect(fault["detail"].string?.contains("cowork could not read its own transcript") == true)
    #expect(fault["detail"].string?.contains("says nothing about the worker") == true)
    #expect(fault["error"].string != nil)
    #expect(events.allSatisfy { $0["event"] != "no-output-yet" })
    #expect(Self.channels(events) == ["stderr"])
    #expect(events.last?["event"] == "ending")
    Self.noWordAboutTheWorkerGoingQuiet(events)
  }
  // @use-case:end binary.monitor.a-quiet-worker-is-not-a-store-fault#unit-tests.a-transcript-cowork-cannot-read-is-said-to-be-coworks-own-fault
}

private extension AQuietWorkerIsNotAStoreFaultTests {
  static var running: Record {
    ToolsRig.record
  }

  static var settled: Record {
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1), exitStatus: 0)
    record.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    return record
  }

  /// Quiet is a claim about the WORKER and its only evidence is bytes read, so
  /// neither the normal case nor cowork's own fault may reach for the word.
  static func noWordAboutTheWorkerGoingQuiet(_ events: [JSON]) {
    for event in events {
      let text = String(decoding: (try? event.bytes()) ?? [], as: UTF8.self).lowercased()
      #expect(!text.contains("quiet"))
      #expect(!text.contains("silent"))
      #expect(!text.contains("stale"))
    }
  }

  /// Which channels published a count at all: one cowork could not read must
  /// not be given an invented zero.
  static func channels(_ events: [JSON]) -> [String] {
    events.filter { $0["event"] == "output" }.compactMap { $0["source"].string }.sorted()
  }

  static func events(_ source: MockMonitor) async throws -> [JSON] {
    try await source.lines.map {
      try JSONDecoder().decode(JSON.self, from: Data($0.utf8))
    }
  }
}

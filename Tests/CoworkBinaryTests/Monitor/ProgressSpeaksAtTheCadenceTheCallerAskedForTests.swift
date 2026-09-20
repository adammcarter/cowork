//: @use-case:binary.monitor.progress_speaks_at_the_cadence_the_caller_asked_for
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.progress_speaks_at_the_cadence_the_caller_asked_for")
struct ProgressSpeaksAtTheCadenceTheCallerAskedForTests {
  @Test func `a short cadence speaks several times where the default speaks once`() async throws {
    let asked = try await Self.watch(every: 0.1, ticks: 5)
    let byDefault = try await Self.watch(every: 60, ticks: 5)
    #expect(asked.filter { $0["event"] == "state" }.count >= 5)
    #expect(byDefault.filter { $0["event"] == "state" }.count == 1)
    #expect(asked.filter { $0["event"] == "state" }.count
      > byDefault.filter { $0["event"] == "state" }.count)
  }

  @Test(arguments: [0.1, 60.0])
  func `the header and the running state are said whatever the cadence`(
    every: Double,
  ) async throws {
    let events = try await Self.watch(every: every, ticks: 5)
    #expect(events.filter { $0["event"] == "header" }.count == 1)
    #expect(events.contains { $0["event"] == "state" && $0["state"] == "running" })
  }

  @Test(arguments: [["--every", "0s"], ["--every", "-1s"], ["--every", "5"]])
  func `a cadence that is not positive seconds is refused before the watch`(
    words: [String],
  ) {
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r"] + words)
    }
  }
}

private extension ProgressSpeaksAtTheCadenceTheCallerAskedForTests {
  /// One watch over a running dispatch, turned the same number of ticks.
  static func watch(every: Double, ticks: Int) async throws -> [JSON] {
    let root = try TemporaryRoot()
    let record = ToolsRig.record
    try await FileRecordStore(root: root.url).create(record)
    try await FileOutputStore(root: root.url).create(record.id)
    let sink = MockMonitor([])
    let clock = ManualClock()
    let watching = Task {
      try await RecordMonitor(
        source: localMonitorSource(root: root.url),
        output: sink,
        clock: clock,
      ).run(
        tokens: [record.id.value],
        session: nil,
        bound: nil,
        every: every,
        rendering: MonitorRendering(include: "state", json: true),
      )
    }
    try await tick(clock, advancing: false)
    for _ in 0 ..< ticks {
      try await tick(clock)
    }
    watching.cancel()
    return await events(sink.lines)
  }

  /// One poll: turn the dial only once the watch is on it, then wait for the
  /// poll it woke to finish before anything is read.
  static func tick(_ clock: ManualClock, advancing: Bool = true) async throws {
    while clock.sleeping == 0 {
      await Task.yield()
    }
    guard advancing else { return }
    clock.advance(by: .milliseconds(100))
    while clock.sleeping == 0 {
      await Task.yield()
    }
  }

  static func events(_ lines: [String]) -> [JSON] {
    lines.compactMap { try? JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }
  }
}

//: @use-case:end binary.monitor.progress_speaks_at_the_cadence_the_caller_asked_for

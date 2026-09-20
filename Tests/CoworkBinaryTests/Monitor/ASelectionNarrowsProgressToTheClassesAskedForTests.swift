//: @use-case:binary.monitor.a_selection_narrows_progress_to_the_classes_asked_for
import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.a_selection_narrows_progress_to_the_classes_asked_for")
struct ASelectionNarrowsProgressToTheClassesAskedForTests {
  @Test func `output alone carries the counts and neither the state nor the echo`() async throws {
    let events = try await Self.watch(include: "output")
    #expect(events.contains { $0["event"] == "output" && $0["arrivals"] != .null })
    #expect(events.allSatisfy { $0["event"] != "state" })
    #expect(events.allSatisfy { $0["text"] == .null })
  }

  @Test func `state alone carries the running state and neither of the others`() async throws {
    let events = try await Self.watch(include: "state")
    #expect(events.contains { $0["event"] == "state" && $0["state"] == "running" })
    #expect(events.allSatisfy { $0["arrivals"] == .null })
    #expect(events.allSatisfy { $0["text"] == .null })
  }

  @Test func `mirror alone carries the echoed words and neither of the others`() async throws {
    let events = try await Self.watch(include: "mirror")
    #expect(events.contains { $0["event"] == "output" && $0["text"] == "hello" })
    #expect(events.allSatisfy { $0["event"] != "state" })
    #expect(events.allSatisfy { $0["arrivals"] == .null })
  }

  @Test func `every class asked for together carries all three`() async throws {
    let events = try await Self.watch(include: "state,output,mirror")
    #expect(events.contains { $0["event"] == "state" })
    #expect(events.contains { $0["arrivals"] != .null })
    #expect(events.contains { $0["text"] == "hello" })
  }

  @Test func `a class this build does not serve is refused rather than dropped`() {
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r", "--include", "mirrors"])
    }
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r", "--include", ""])
    }
  }
}

private extension ASelectionNarrowsProgressToTheClassesAskedForTests {
  /// One watch over a running dispatch that has already written to stdout.
  static func watch(include: String) async throws -> [JSON] {
    let root = try TemporaryRoot()
    let record = ToolsRig.record
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.create(record.id)
    try await store.append(Data("hello".utf8), to: .stdout, of: record.id)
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
        every: 0.1,
        rendering: MonitorRendering(include: include, json: true),
      )
    }
    try await tick(clock, advancing: false)
    try await tick(clock)
    watching.cancel()
    return await (sink.lines).compactMap {
      try? JSONDecoder().decode(JSON.self, from: Data($0.utf8))
    }
  }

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
}

//: @use-case:end binary.monitor.a_selection_narrows_progress_to_the_classes_asked_for

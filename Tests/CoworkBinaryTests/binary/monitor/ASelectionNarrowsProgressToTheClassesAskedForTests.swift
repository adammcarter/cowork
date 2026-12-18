import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for")
struct ASelectionNarrowsProgressToTheClassesAskedForTests {
  // @use-case:binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.output-alone-carries-the-counts-and-neither-the-state-nor-the-echo
  @Test func `output alone carries the counts and neither the state nor the echo`() async throws {
    let events = try await Self.watch(include: "output")
    #expect(events.contains { $0["event"] == "output" && $0["arrivals"] != .null })
    #expect(events.allSatisfy { $0["event"] != "state" })
    #expect(events.allSatisfy { $0["text"] == .null })
  }

  // @use-case:end binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.output-alone-carries-the-counts-and-neither-the-state-nor-the-echo

  // @use-case:binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.state-alone-carries-the-running-state-and-neither-of-the-others
  @Test func `state alone carries the running state and neither of the others`() async throws {
    let events = try await Self.watch(include: "state")
    #expect(events.contains { $0["event"] == "state" && $0["state"] == "running" })
    #expect(events.allSatisfy { $0["arrivals"] == .null })
    #expect(events.allSatisfy { $0["text"] == .null })
  }

  // @use-case:end binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.state-alone-carries-the-running-state-and-neither-of-the-others

  // @use-case:binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.mirror-alone-carries-the-echoed-words-and-neither-of-the-others
  @Test func `mirror alone carries the echoed words and neither of the others`() async throws {
    let events = try await Self.watch(include: "mirror")
    #expect(events.contains { $0["event"] == "output" && $0["text"] == "hello" })
    #expect(events.allSatisfy { $0["event"] != "state" })
    #expect(events.allSatisfy { $0["arrivals"] == .null })
  }

  // @use-case:end binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.mirror-alone-carries-the-echoed-words-and-neither-of-the-others

  // @use-case:binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.every-class-asked-for-together-carries-all-three
  @Test func `every class asked for together carries all three`() async throws {
    let events = try await Self.watch(include: "state,output,mirror")
    #expect(events.contains { $0["event"] == "state" })
    #expect(events.contains { $0["arrivals"] != .null })
    #expect(events.contains { $0["text"] == "hello" })
  }

  // @use-case:end binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.every-class-asked-for-together-carries-all-three

  // @use-case:binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.a-class-this-build-does-not-serve-is-refused-rather-than-dropped
  @Test func `a class this build does not serve is refused rather than dropped`() {
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r", "--include", "mirrors"])
    }
    #expect(throws: (any Error).self) {
      try MonitorCommand.parse(["id", "--records", "/r", "--include", ""])
    }
  }
  // @use-case:end binary.monitor.a-selection-narrows-progress-to-the-classes-asked-for#unit-tests.a-class-this-build-does-not-serve-is-refused-rather-than-dropped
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

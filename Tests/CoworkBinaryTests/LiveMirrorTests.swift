//: @use-case:binary.live_mirror
import CoworkCLI
import CoworkRecords
import Foundation
import Testing
import TestSupport

@Suite("binary.live_mirror")
struct LiveMirrorTests {
  @Test func `final bytes before ending`() async throws {
    let root = try TemporaryRoot()
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .succeeded, at: Date())
    record.completion = Completion(at: Date(), processObserved: true)
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.append(Data("already redacted".utf8), to: .stdout, of: record.id)
    try await store.seal(record.id)
    let sink = FakeMonitor([])
    let monitor = RecordMonitor(source: localMonitorSource(root: root.url), output: sink)
    #expect(try await monitor.run(
      tokens: [record.id.value],
      session: nil,
      bound: 0,
      every: 60,
      rendering: MonitorRendering(include: "mirror", json: true),
    ) == 0)
    let lines = await sink.lines
    #expect(lines.contains { $0.contains("already redacted") && $0.contains("output") })
  }

  @Test func `follows each tick and honors cancellation`() async throws {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.create(record.id)
    let sink = FakeMonitor([])
    let clock = ManualClock()
    let monitor = RecordMonitor(
      source: localMonitorSource(root: root.url),
      output: sink,
      clock: clock,
    )
    let task = Task { try await monitor.run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 60,
      rendering: MonitorRendering(include: "mirror", json: true),
    ) }
    while clock.sleeping == 0 {
      await Task.yield()
    }
    try await store.append(Data("first".utf8), to: .stdout, of: record.id)
    try await store.append(Data("error".utf8), to: .stderr, of: record.id)
    clock.advance(by: .milliseconds(100))
    while clock.sleeping == 0 {
      await Task.yield()
    }
    clock.advance(by: .milliseconds(100))
    while clock.sleeping == 0 {
      await Task.yield()
    }
    let lines = await sink.lines
    #expect(lines.filter { $0.contains("first") }.count == 1)
    #expect(lines.filter { $0.contains("error") }.count == 1)
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test(.soak) func `echo is bounded`() async throws {
    let root = try TemporaryRoot()
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .succeeded, at: Date())
    record.completion = Completion(at: Date(), processObserved: true)
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.append(Data(repeating: 65, count: 2 * 1024 * 1024), to: .stdout, of: record.id)
    let sink = FakeMonitor([])
    let monitor = RecordMonitor(source: localMonitorSource(root: root.url), output: sink)
    _ = try await monitor.run(
      tokens: [record.id.value],
      session: nil,
      bound: 0,
      every: 60,
      rendering: MonitorRendering(include: "mirror", json: true),
    )
    let lines = await sink.lines
    #expect(lines.filter { $0.contains("byte-count") }.count == 64)
  }
}

//: @use-case:end binary.live_mirror

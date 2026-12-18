import CoworkCLI
import Foundation
import Testing
import TestSupport
@testable import CoworkRecords

@Suite("binary.live-mirror")
struct LiveMirrorTests {
  // @use-case:binary.live-mirror#unit-tests.atomic-replacement-keeps-an-opened-snapshot-readable
  @Test(arguments: ["output.json", "stdout.log", "stderr.log"])
  func `atomic replacement keeps an opened snapshot readable`(name: String) async throws {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    for stream in WorkerStream.allCases {
      try await store.append(Data("before".utf8), to: stream, of: record.id)
    }
    let directory = root.url.appending(path: "dispatches/\(record.id.value)")
    let target = directory.appending(path: name)
    let replacement = name == "output.json"
      ? Data("{\"dropped\":{},\"redactions\":{\"stdout\":1}}".utf8) : Data("after".utf8)
    let inspecting = try MockInterceptingFileStatus(at: target.path) {
      try AtomicRecordFile(url: target).write(replacement)
    }
    let follower: any OutputFollowing = FileOutputFollower(root: root.url, inspecting: inspecting)
    let stream: WorkerStream = name == "stderr.log" ? .stderr : .stdout

    let snapshot = try await follower.tail(stream, of: record.id, after: 0, limit: 1024)
    let next = try await follower.tail(stream, of: record.id, after: 0, limit: 1024)

    #expect(snapshot.bytes == Data("before".utf8))
    #expect(next.bytes == (name == "output.json" ? Data("before".utf8) : replacement))
    #expect(snapshot.redactions == 0)
    #expect(next.redactions == (name == "output.json" ? 1 : 0))
  }

  // @use-case:end binary.live-mirror#unit-tests.atomic-replacement-keeps-an-opened-snapshot-readable

  // @use-case:binary.live-mirror#unit-tests.an-unrecoverable-mirror-failure-names-the-path-and-failed-rule
  @Test
  func `an unrecoverable mirror failure names the path and failed rule`() async throws {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.append(Data("private output".utf8), to: .stdout, of: record.id)
    let path = root.url.appending(path: "dispatches/\(record.id.value)/output.json")
    try FileManager.default.linkItem(at: path, to: root.url.appending(path: "alias"))
    let sink = MockMonitor([])
    let monitor = RecordMonitor(source: localMonitorSource(root: root.url), output: sink)

    do {
      _ = try await monitor.run(
        tokens: [record.id.value],
        session: nil,
        bound: nil,
        every: 60,
        rendering: MonitorRendering(include: "mirror", json: true),
      )
      Issue.record("A multiply linked ledger must be refused")
    } catch {
      #expect(String(describing: error).contains(path.path))
      #expect(String(describing: error).contains("link"))
      #expect(!String(describing: error).contains("private output"))
    }
    #expect(await sink.lines.allSatisfy { !$0.contains("\"event\":\"ending\"") })
  }

  // @use-case:end binary.live-mirror#unit-tests.an-unrecoverable-mirror-failure-names-the-path-and-failed-rule

  // @use-case:binary.live-mirror#unit-tests.final-bytes-before-ending
  @Test func `final bytes before ending`() async throws {
    let root = try TemporaryRoot()
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .succeeded, at: Date())
    record.completion = Completion(at: Date(), processObserved: true)
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.append(Data("already redacted".utf8), to: .stdout, of: record.id)
    try await store.seal(record.id)
    let sink = MockMonitor([])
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

  // @use-case:end binary.live-mirror#unit-tests.final-bytes-before-ending

  // @use-case:binary.live-mirror#unit-tests.follows-each-tick-and-honors-cancellation
  @Test func `follows each tick and honors cancellation`() async throws {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.create(record.id)
    let sink = MockMonitor([])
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

  // @use-case:end binary.live-mirror#unit-tests.follows-each-tick-and-honors-cancellation

  // @use-case:binary.live-mirror#unit-tests.echo-is-bounded
  @Test(.soak) func `echo is bounded`() async throws {
    let root = try TemporaryRoot()
    var record = WaitStage.record(WaitStage.mint())
    record.ending = Ending(state: .succeeded, at: Date())
    record.completion = Completion(at: Date(), processObserved: true)
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.append(Data(repeating: 65, count: 2 * 1024 * 1024), to: .stdout, of: record.id)
    let sink = MockMonitor([])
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
  // @use-case:end binary.live-mirror#unit-tests.echo-is-bounded
}

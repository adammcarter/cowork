import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.arrivals-move-only-on-the-channel-that-spoke")
struct ArrivalsMoveOnlyOnTheChannelThatSpokeTests {
  // @use-case:binary.monitor.arrivals-move-only-on-the-channel-that-spoke#unit-tests.only-the-channel-that-received-bytes-counts-an-arrival
  @Test(arguments: [WorkerStream.stdout, .stderr])
  func `only the channel that received bytes counts an arrival`(
    speaking: WorkerStream,
  ) async throws {
    let silent: WorkerStream = speaking == .stdout ? .stderr : .stdout
    let stage = try await Self.stage()
    try await stage.store.append(Data("hello".utf8), to: speaking, of: stage.record.id)
    let watch = Self.watch(stage)
    try await Self.tick(stage.clock, advancing: false)
    try await Self.tick(stage.clock)
    try await stage.store.append(Data("!!".utf8), to: speaking, of: stage.record.id)
    try await Self.tick(stage.clock)
    watch.cancel()
    let events = try await Self.events(stage.sink)
    #expect(Self.counts(events, on: speaking) == [[5, 1], [5, 1], [7, 2]])
    #expect(Self.counts(events, on: silent) == [[0, 0], [0, 0], [0, 0]])
  }

  // @use-case:end binary.monitor.arrivals-move-only-on-the-channel-that-spoke#unit-tests.only-the-channel-that-received-bytes-counts-an-arrival

  // @use-case:binary.monitor.arrivals-move-only-on-the-channel-that-spoke#unit-tests.a-worker-speaking-on-one-channel-is-never-read-as-silence
  @Test(arguments: [WorkerStream.stdout, .stderr])
  func `a worker speaking on one channel is never read as silence`(
    speaking: WorkerStream,
  ) async throws {
    let stage = try await Self.stage()
    try await stage.store.append(Data("diagnostic".utf8), to: speaking, of: stage.record.id)
    let watch = Self.watch(stage)
    try await Self.tick(stage.clock, advancing: false)
    watch.cancel()
    let events = try await Self.events(stage.sink)
    let spoke = try #require(events.first {
      $0["event"] == "output" && $0["source"] == .string(speaking.rawValue)
    })
    #expect(spoke["bytes"] == .integer(10))
    #expect(spoke["arrivals"] == .integer(1))
    #expect(events.allSatisfy { $0["event"] != "no-output-yet" })
  }
  // @use-case:end binary.monitor.arrivals-move-only-on-the-channel-that-spoke#unit-tests.a-worker-speaking-on-one-channel-is-never-read-as-silence
}

private extension ArrivalsMoveOnlyOnTheChannelThatSpokeTests {
  struct Stage {
    let root: TemporaryRoot
    let record: Record
    let store: FileOutputStore
    let sink: MockMonitor
    let clock: ManualClock
  }

  static func stage() async throws -> Stage {
    let root = try TemporaryRoot()
    let record = WaitStage.record(WaitStage.mint())
    try await FileRecordStore(root: root.url).create(record)
    let store = FileOutputStore(root: root.url)
    try await store.create(record.id)
    return Stage(
      root: root,
      record: record,
      store: store,
      sink: MockMonitor([]),
      clock: ManualClock(),
    )
  }

  static func watch(_ stage: Stage) -> Task<Int32, any Error> {
    let monitor = RecordMonitor(
      source: localMonitorSource(root: stage.root.url),
      output: stage.sink,
      clock: stage.clock,
    )
    return Task { try await monitor.run(
      tokens: [stage.record.id.value],
      session: nil,
      bound: nil,
      every: 0.1,
      rendering: MonitorRendering(include: "output", json: true),
    ) }
  }

  /// One poll: the dial is turned only once the watch is actually on it, and
  /// waited on again so the poll it woke has finished before anything is read.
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

  /// Every `[bytes, arrivals]` this channel published, poll by poll.
  static func counts(_ events: [JSON], on stream: WorkerStream) -> [[Int64]] {
    events
      .filter { $0["event"] == "output" && $0["source"] == .string(stream.rawValue) }
      .compactMap {
        guard let bytes = $0["bytes"].integer, let arrivals = $0["arrivals"].integer
        else { return nil }
        return [bytes, arrivals]
      }
  }

  static func events(_ sink: MockMonitor) async throws -> [JSON] {
    try await sink.lines.map {
      try JSONDecoder().decode(JSON.self, from: Data($0.utf8))
    }
  }
}

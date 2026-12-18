import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.the-header-is-a-closed-set")
struct TheHeaderIsAClosedSetTests {
  // @use-case:binary.monitor.the-header-is-a-closed-set#unit-tests.the-header-names-the-dispatch-the-backend-and-the-bound
  @Test(arguments: [nil, 2.0] as [Double?])
  func `the header names the dispatch, the backend and the bound`(bound: Double?) async throws {
    let record = Self.settled(Self.record(1))
    let source = MockMonitor([[record]])
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: bound,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    let headers = try await Self.events(source).filter { $0["event"] == "header" }
    #expect(headers.count == 1)
    let header = try #require(headers.first)
    #expect(header["dispatch"] == .string(record.id.value))
    #expect(header["backend"] == .string(record.backend))
    #expect(header["bound"] == .string(bound.map { "\($0)s" } ?? "none"))
  }

  // @use-case:end binary.monitor.the-header-is-a-closed-set#unit-tests.the-header-names-the-dispatch-the-backend-and-the-bound

  // @use-case:binary.monitor.the-header-is-a-closed-set#unit-tests.those-three-keys-are-the-whole-header
  @Test func `those three keys are the whole header`() async throws {
    let record = Self.settled(Self.record(1))
    let source = MockMonitor([[record]])
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "state,output,mirror", json: true),
    )
    let header = try #require(await Self.events(source).first { $0["event"] == "header" })
    let claims = try Set(#require(header.object).keys).subtracting(["event", "t"])
    #expect(claims == ["dispatch", "backend", "bound"])
  }

  // @use-case:end binary.monitor.the-header-is-a-closed-set#unit-tests.those-three-keys-are-the-whole-header

  // @use-case:binary.monitor.the-header-is-a-closed-set#unit-tests.each-dispatch-is-headed-once-however-many-polls-it-takes
  @Test func `each dispatch is headed once, however many polls it takes`() async throws {
    let first = Self.record(1)
    let second = Self.record(2)
    let running = [first, second]
    let ended = [Self.settled(first), Self.settled(second)]
    let source = MockMonitor([running, running, ended])
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [first.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    let headers = try await Self.events(source).filter { $0["event"] == "header" }
    #expect(headers.count == 2)
    #expect(Set(headers.compactMap { $0["dispatch"].string })
      == [first.id.value, second.id.value])
  }
  // @use-case:end binary.monitor.the-header-is-a-closed-set#unit-tests.each-dispatch-is-headed-once-however-many-polls-it-takes
}

private extension TheHeaderIsAClosedSetTests {
  static func record(_ seed: UInt64) -> Record {
    var generator = SeededGenerator(seed: seed)
    return Record(
      id: DispatchID(minting: &generator, at: seed),
      backend: "stub/tiny",
      intent: "Read testing",
      origin: ToolsRig.hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
    )
  }

  static func settled(_ record: Record) -> Record {
    var settled = record
    settled.ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1), exitStatus: 0)
    settled.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    return settled
  }

  static func events(_ source: MockMonitor) async throws -> [JSON] {
    try await source.lines.map {
      let prefix = "monitor: "
      let text = $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0
      return try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }
  }
}

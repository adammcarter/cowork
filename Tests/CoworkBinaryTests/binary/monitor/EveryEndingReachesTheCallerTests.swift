import CoworkRecords
import CoworkToolKit
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.every-ending-reaches-the-caller")
struct EveryEndingReachesTheCallerTests {
  // @use-case:binary.monitor.every-ending-reaches-the-caller#unit-tests.each-ending-is-said-out-loud-and-carried-into-the-status
  @Test(arguments: DispatchState.allCases.filter(\.isEnding), [true, false])
  func `each ending is said out loud and carried into the status`(
    state: DispatchState,
    json: Bool,
  ) async throws {
    let record = Self.settled(state)
    let source = MockMonitor([[record]])
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: json),
    )
    #expect(status == (state == .succeeded ? 0 : 1))
    let endings = try await Self.events(source).filter { $0["event"] == "ending" }
    #expect(endings.count == 1)
    #expect(endings.first?["state"] == .string(state.rawValue))
  }

  // @use-case:end binary.monitor.every-ending-reaches-the-caller#unit-tests.each-ending-is-said-out-loud-and-carried-into-the-status

  // @use-case:binary.monitor.every-ending-reaches-the-caller#unit-tests.no-selection-a-caller-can-make-silences-an-ending
  @Test(arguments: ["none", "state", "output", "mirror", "state,output,mirror"])
  func `no selection a caller can make silences an ending`(include: String) async throws {
    let record = Self.settled(.cancelled)
    let source = MockMonitor([[record]])
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: include, json: true),
    )
    #expect(status == 1)
    let endings = try await Self.events(source).filter { $0["event"] == "ending" }
    #expect(endings.first?["state"] == "cancelled")
  }

  // @use-case:end binary.monitor.every-ending-reaches-the-caller#unit-tests.no-selection-a-caller-can-make-silences-an-ending

  // @use-case:binary.monitor.every-ending-reaches-the-caller#unit-tests.an-expired-bound-and-an-unresolvable-token-are-not-endings
  @Test func `an expired bound and an unresolvable token are not endings`() async throws {
    let running = MockMonitor([[Self.running]])
    #expect(try await RecordMonitor(source: running, output: running).run(
      tokens: [Self.running.id.value],
      session: nil,
      bound: 0,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    ) == 75)
    #expect(try await Self.events(running).allSatisfy { $0["event"] != "ending" })
    let unknown = MockMonitor([])
    #expect(try await RecordMonitor(source: unknown, output: unknown).run(
      tokens: ["d_00000000000000000000000009"],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    ) == 66)
    #expect(try await Self.events(unknown).allSatisfy { $0["event"] != "ending" })
  }
  // @use-case:end binary.monitor.every-ending-reaches-the-caller#unit-tests.an-expired-bound-and-an-unresolvable-token-are-not-endings
}

private extension EveryEndingReachesTheCallerTests {
  /// A dispatch that has not ended: an expired bound must not read as an ending.
  static var running: Record {
    ToolsRig.record
  }

  static func settled(_ state: DispatchState) -> Record {
    var record = ToolsRig.record
    record.ending = Ending(
      state: state,
      at: Date(timeIntervalSince1970: 1),
      exitStatus: state == .succeeded ? 0 : 1,
    )
    record.completion = Completion(at: Date(timeIntervalSince1970: 1), processObserved: true)
    return record
  }

  static func events(_ source: MockMonitor) async throws -> [JSON] {
    try await source.lines.map {
      let prefix = "monitor: "
      let text = $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0
      return try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }
  }
}

import CoworkConfig
import CoworkDaemon
import CoworkRecords
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.watches-durable-completion")
struct WatchesDurableCompletionTests {
  // @use-case:binary.monitor.watches-durable-completion#unit-tests.durable
  @Test func durable() async throws {
    try await Self.prove()
  }
  // @use-case:end binary.monitor.watches-durable-completion#unit-tests.durable
}

private extension WatchesDurableCompletionTests {
  static func prove() async throws {
    var record = ToolsRig.record
    record.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    let pending = record
    record.completion = Completion(at: Date(), processObserved: true)
    let source = MockMonitor([[pending], [record]])
    let result = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: 2,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    #expect(result == 0)
    // The boundary notice, this dispatch's header, then the one ending.
    #expect(await source.lines.count == 3)
    let held = MockMonitor([[pending]])
    #expect(try await RecordMonitor(source: held, output: held).run(
      tokens: [record.id.value],
      session: nil,
      bound: 0,
      every: 1,
      rendering: MonitorRendering(include: "none", json: false),
    ) == 75)
    #expect(await held.lines.count == 2)
  }
}

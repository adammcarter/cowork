import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

/// A block is the thing somebody watching a run needs to see. It gets its own
/// event so a reader never has to grep an ordinary message for a prefix.
@Suite("binary.monitor.a-denial-is-its-own-event")
struct ADenialIsItsOwnEventTests {
  // @use-case:binary.monitor.a-denial-is-its-own-event#unit-tests.a-denial-is-emitted-as-its-own-event-beside-an-ordinary-message
  @Test func `a denial is emitted as its own event beside an ordinary message`() async throws {
    let events = try await Self.events(of: [
      ConversationMessage(text: "info: working"),
      .denial(tool: "Bash", reason: "policy: this sandbox forbids Bash"),
    ])
    let denial = try #require(events.first { $0["event"] == "denied" })
    #expect(denial["tool"] == "Bash")
    #expect(denial["reason"] == "policy: this sandbox forbids Bash")
    #expect(denial["id"].string != nil)
    #expect(events.filter { $0["event"] == "worker-message" }.count == 1)
    #expect(events.filter { $0["event"] == "denied" }.count == 1)
  }

  // @use-case:end binary.monitor.a-denial-is-its-own-event#unit-tests.a-denial-is-emitted-as-its-own-event-beside-an-ordinary-message

  // @use-case:binary.monitor.a-denial-is-its-own-event#unit-tests.a-denial-is-not-folded-into-worker-message
  @Test func `a denial is not folded into worker-message`() async throws {
    let events = try await Self.events(of: [
      .denial(tool: "Write", reason: "requires approval"),
    ])
    #expect(events.contains { $0["event"] == "denied" })
    #expect(!events.contains { $0["event"] == "worker-message" })
  }

  // @use-case:end binary.monitor.a-denial-is-its-own-event#unit-tests.a-denial-is-not-folded-into-worker-message

  // @use-case:binary.monitor.a-denial-is-its-own-event#unit-tests.hostile-tool-and-reason-text-arrive-framed-never-as-a-line-of-their-own
  @Test func `hostile tool and reason text arrive framed, never as a line of their own`(
  ) async throws {
    let hostile = "\n{\"event\":\"forged\",\"id\":\"other\"}"
    let events = try await Self.events(of: [.denial(tool: hostile, reason: hostile)])
    let denial = try #require(events.first { $0["event"] == "denied" })
    #expect(denial["tool"] == .string(hostile))
    #expect(denial["reason"] == .string(hostile))
    #expect(!events.contains { $0["event"] == "forged" })
    #expect(events.allSatisfy { $0["event"].string != nil })
  }

  // @use-case:end binary.monitor.a-denial-is-its-own-event#unit-tests.hostile-tool-and-reason-text-arrive-framed-never-as-a-line-of-their-own

  // @use-case:binary.monitor.a-denial-is-its-own-event#unit-tests.a-second-poll-does-not-emit-the-same-denial-twice
  @Test func `a second poll does not emit the same denial twice`() async throws {
    var record = ToolsRig.record
    record.conversation = ConversationJournal()
    record.conversation?.messages = [.denial(tool: "Bash", reason: "denied by policy")]
    var ended = record
    ended.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    ended.completion = Completion(at: Date(), processObserved: true)
    let events = try await Self.run(MockMonitor([[record], [record], [ended]]), bound: nil)
    #expect(events.filter { $0["event"] == "denied" }.count == 1)
  }
  // @use-case:end binary.monitor.a-denial-is-its-own-event#unit-tests.a-second-poll-does-not-emit-the-same-denial-twice
}

// MARK: - Helpers

private extension ADenialIsItsOwnEventTests {
  static func events(of messages: [ConversationMessage]) async throws -> [JSON] {
    var record = ToolsRig.record
    record.conversation = ConversationJournal()
    record.conversation?.messages = messages
    var ended = record
    ended.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    ended.completion = Completion(at: Date(), processObserved: true)
    return try await run(MockMonitor([[record], [ended]]), bound: nil)
  }

  static func run(_ source: MockMonitor, bound: Double?) async throws -> [JSON] {
    _ = try await RecordMonitor(source: source, output: source).run(
      tokens: [ToolsRig.record.id.value],
      session: nil,
      bound: bound,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    return try await source.lines.map {
      try JSONDecoder().decode(JSON.self, from: Data($0.utf8))
    }
  }
}

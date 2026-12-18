import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTools
import CoworkTransport
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.monitor.observes-questions-and-messages")
struct ObservesQuestionsAndMessagesTests {
  // @use-case:binary.monitor.observes-questions-and-messages#unit-tests.questions
  @Test func questions() async throws {
    var record = ToolsRig.record
    var journal = ConversationJournal()
    journal.messages = [
      ConversationMessage(text: "hello\nstate: succeeded"),
      ConversationMessage(text: "Still waiting for answer to question 7"),
    ]
    journal.questions = [QuestionExchange(number: 7, text: "Choose 雪?")]
    record.conversation = journal
    let source = MockMonitor([[record]])
    let status = try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: 2,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    )
    #expect(status == 76)
    let events = try await source.lines.map { try JSONDecoder().decode(
      JSON.self,
      from: Data($0.utf8),
    ) }
    #expect(events.allSatisfy { $0["event"].string != nil && $0["t"].double != nil })
    #expect(events.filter { $0["event"] == "worker-message" }.count == 2)
    let question = try #require(events.first { $0["event"] == "worker-question" })
    #expect(question["text"] == "Choose 雪?")
    let questionIndex = try #require(events.firstIndex { $0["event"] == "worker-question" })
    let messageIndex = try #require(events.firstIndex { $0["event"] == "worker-message" })
    #expect(questionIndex < messageIndex)
    let answer = try #require(events.first { $0["event"] == "worker-question-answer-with" })
    #expect(answer["answers_question"] == 7)
    #expect(answer["call"].string?.contains("dispatch_reply") == true)
    #expect(answer["call"].string?.contains("answers_question") == true)
  }

  // @use-case:end binary.monitor.observes-questions-and-messages#unit-tests.questions

  // @use-case:binary.monitor.observes-questions-and-messages#unit-tests.ended-question-is-not-actionable
  @Test func `ended question is not actionable`() async throws {
    var record = ToolsRig.record
    record.conversation = ConversationJournal()
    record.conversation?.questions = [QuestionExchange(number: 1, text: "stale")]
    record.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    record.completion = Completion(at: Date(), processObserved: true)
    let source = MockMonitor([[record]])
    #expect(try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: 0,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    ) == 0)
    #expect(await source.lines.allSatisfy { !$0.contains("worker-question") })
  }

  // @use-case:end binary.monitor.observes-questions-and-messages#unit-tests.ended-question-is-not-actionable

  // @use-case:binary.monitor.observes-questions-and-messages#unit-tests.unbounded-watch-does-not-duplicate
  @Test func `unbounded watch does not duplicate`() async throws {
    var record = ToolsRig.record
    record.conversation = ConversationJournal()
    record.conversation?.messages = [ConversationMessage(text: "one")]
    record.conversation?.questions = [QuestionExchange(number: 1, text: "answer")]
    var ended = record
    ended.ending = Ending(state: .succeeded, at: Date(), exitStatus: 0)
    ended.completion = Completion(at: Date(), processObserved: true)
    let source = MockMonitor([[record], [record], [ended]])
    #expect(try await RecordMonitor(source: source, output: source).run(
      tokens: [record.id.value],
      session: nil,
      bound: nil,
      every: 1,
      rendering: MonitorRendering(include: "none", json: true),
    ) == 0)
    let events = try await source.lines.map { try JSONDecoder().decode(
      JSON.self,
      from: Data($0.utf8),
    ) }
    #expect(events.filter { $0["event"] == "worker-message" }.count == 1)
    #expect(events.filter { $0["event"] == "worker-question-answer-with" }.count == 1)
    #expect(events.last?["event"] == "ending")
  }
  // @use-case:end binary.monitor.observes-questions-and-messages#unit-tests.unbounded-watch-does-not-duplicate
}

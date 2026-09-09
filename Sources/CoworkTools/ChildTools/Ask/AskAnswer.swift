import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum AskAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try context.childID()
    let question = try WriteArguments.text(arguments, "question")
    let number = try await context.questions.number(for: question, id: id, context: context)
    while true {
      try Task.checkCancellation()
      let result = try await context.ask { .conversationStatus(request: $0, id: id) }
      guard case let .conversationStatus(view) = result else { return WriteResult.refusal(result) }
      let journal = view.journal
      if let answer = journal.questions.first(where: { $0.number == number })?.answer {
        await context.questions.delivered(question)
        return ToolResult(fields: [
          "answer": .string(answer),
          "question-id": .integer(Int64(number)),
        ])
      }
      try await Task.sleep(for: .milliseconds(250))
    }
  }
}

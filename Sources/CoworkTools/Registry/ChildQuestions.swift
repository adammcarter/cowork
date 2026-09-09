import CoworkRecords
import CoworkToolKit

/// Pending publication tasks prevent actor reentrancy from publishing a question twice.
actor ChildQuestions {
  private var pending: [String: Task<Int, any Error>] = [:]
  func number(for text: String, id: DispatchID, context: WriteContext) async throws -> Int {
    let key = text.utf8.map { String($0, radix: 16) }.joined(separator: ":")
    if let task = pending[key] {
      return try await task.value
    }
    let task = Task {
      let journal = try await context.conversation(.ask(text), id: id)
      guard let question = journal.questions.last
      else { throw ToolFailure(message: "question was not published") }
      return question.number
    }
    pending[key] = task
    do { return try await task.value } catch { pending[key] = nil
      throw error
    }
  }

  func delivered(_ text: String) {
    let key = text.utf8.map { String($0, radix: 16) }.joined(separator: ":")
    pending[key] = nil
  }
}

import CoworkContract
import CoworkToolKit

/// The durable journal supplies identity across MCP restarts. Tasks coalesce live callers
/// until their answer is delivered, including a parent answering during publication.
actor ChildQuestions {
  private var pending: [String: Task<Int, any Error>] = [:]
  func number(for text: String, id: DispatchID, context: WriteContext) async throws -> Int {
    let key = id.value + ":" + text
    if let held = pending[key] {
      return try await held.value
    }
    let task = Task {
      let journal = try await context.conversation(.ask(text), id: id)
      guard let question = journal.questions.last, question.text == text
      else { throw ToolFailure(.questionNotPublished, "question was not published") }
      return question.number
    }
    pending[key] = task
    do { return try await task.value } catch {
      pending[key] = nil
      throw error
    }
  }

  func delivered(_ text: String, id: DispatchID) {
    pending[id.value + ":" + text] = nil
  }
}

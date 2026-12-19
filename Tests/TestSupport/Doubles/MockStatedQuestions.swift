import CoworkContract
import CoworkRecords
import CoworkRegistry

/// `QuestionWatching` with nothing behind it: a test says which dispatches have
/// a question outstanding, and they have one. The mechanism that would really
/// answer this — the child tool, the conversation, the reply — is a later slice,
/// and the rule that a wait never sleeps on a worker asking its caller something
/// is provable without it.
public actor MockStatedQuestions: QuestionWatching {
  private var outstanding: [DispatchID: Question]

  public init(_ outstanding: [DispatchID: Question] = [:]) {
    self.outstanding = outstanding
  }

  public func question(for id: DispatchID) -> Question? {
    outstanding[id]
  }

  public func ask(_ question: Question, of id: DispatchID) {
    outstanding[id] = question
  }

  public func answered(_ id: DispatchID) {
    outstanding[id] = nil
  }
}

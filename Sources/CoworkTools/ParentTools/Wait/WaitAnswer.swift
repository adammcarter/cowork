import CoworkContract
import CoworkToolKit

enum WaitAnswer {
  static func fields(_ waited: Waited) -> JSON {
    switch waited {
    case let .awaitingInput(turn):
      [
        "reason": "turn_ended",
        "expected_turn_id": .integer(Int64(turn)),
        "turn": .integer(Int64(turn)),
      ]
    case let .askedItsCaller(question):
      [
        "reason": "asked_its_caller",
        "question": ["number": .integer(Int64(question.number)), "text": .string(question.text)],
      ]
    case let .ended(ending): ["reason": "ended", "state": .string(ending.state.rawValue)]
    }
  }
}

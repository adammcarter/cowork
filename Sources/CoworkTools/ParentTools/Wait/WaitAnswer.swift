import CoworkContract
import CoworkToolKit

enum WaitAnswer {
  static func fields(_ waited: Waited) -> JSON {
    switch waited {
    case let .boundElapsed(after, count):
      let parts = after.components
      return [
        "reason": "bound_elapsed",
        "waits-run-out": .integer(Int64(count)),
        "seconds": .number(Double(parts.seconds) + Double(parts.attoseconds) / 1e18),
      ]
    case let .awaitingInput(turn):
      return [
        "reason": "turn_ended",
        "expected_turn_id": .integer(Int64(turn)),
        "turn": .integer(Int64(turn)),
      ]
    case let .askedItsCaller(question):
      return [
        "reason": "asked_its_caller",
        "question": ["number": .integer(Int64(question.number)), "text": .string(question.text)],
      ]
    case let .ended(ending): return ["reason": "ended", "state": .string(ending.state.rawValue)]
    default: return [:]
    }
  }
}

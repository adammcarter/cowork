import CoworkFiles
import CoworkRecords

/// A changed-backend refusal, written as a question the agent can put to its user.
///
/// Four things, and nothing else. Every field that moved with both ends of each,
/// because reporting the first and stopping would leave half a question. Both
/// fingerprints, or the acknowledgement named below is one nobody could
/// construct. The exact way through. And no judgement: cowork will not learn
/// which changes are safe, and the decision belongs to the person the agent is
/// about to ask.
enum BackendChangeRefusal {
  static func lines(_ transition: BackendTransition, _ moved: [BackendDifference]) -> [String] {
    var lines = ["conversation.backend_changed: the backend row moved since the predecessor ran."]
    if moved.isEmpty {
      lines.append("fields: not recorded for this predecessor")
    } else {
      lines.append("fields:")
      lines += moved.map { "  \($0.field)  \($0.before) → \($0.after)" }
    }
    lines.append("predecessor: \(transition.predecessor.value)")
    lines.append("predecessor_fingerprint: \(transition.predecessorFingerprint)")
    lines.append("current_fingerprint: \(transition.currentFingerprint)")
    lines.append(
      "send acknowledge_changed_backend with exactly those three values to continue anyway.",
    )
    return lines
  }
}

import CoworkContract

extension V1Loader {
  /// The two keys a version 1 row may leave out, and what an absent one means:
  /// the answer is all of stdout, and success is the exit status.
  static let rowDefaults: [String: ConfigValue] = [
    "output": .string(OutputMode.raw.rawValue),
    "verdict": .string(VerdictRule.exitCode.rawValue),
  ]

  /// The document with each CLI row's absent `output` and `verdict` filled in,
  /// before the shape check reads it. Nothing else is filled: a row that leaves
  /// out its approval posture is refused, never given one.
  static func defaulted(_ document: [String: ConfigValue]) -> [String: ConfigValue] {
    guard let clis = document["cli"]?.table else { return document }
    var result = document
    result["cli"] = .table(clis.mapValues { value in
      guard var row = value.table else { return value }
      for (key, fallback) in rowDefaults where row[key] == nil {
        row[key] = fallback
      }
      return .table(row)
    })
    return result
  }

  /// A row without `approval` is told which postures it may declare. Only the
  /// row's author knows what its flags buy, so the refusal says what to add and
  /// the loader invents nothing.
  static func worded(_ refusal: Refusal) -> Refusal {
    guard case let .missingKey(at: path) = refusal else { return refusal }
    let segments = path.split(separator: ".")
    guard segments.count == 3, segments.first == "cli", segments.last == "approval" else {
      return refusal
    }
    return .mustDeclare(at: path, allowed: ApprovalPosture.allCases.map(\.rawValue))
  }
}

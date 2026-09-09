extension V1Loader {
  /// Durations must be positive; retention byte ceilings may also be zero.
  static func boundRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    let session = [
      "turn_seconds",
      "input_wait_seconds",
      "total_seconds",
    ].map { ("\(path).session.\($0)", row["session"]?.table?[$0]?.integer) }
    return boundRefusals(
      [("\(path).timeout_seconds", row["timeout_seconds"]?.integer)] + session,
      minimum: 1,
    )
  }

  static func boundRefusals(
    _ bounds: [(String, Int?)], minimum: Int,
  ) -> [Refusal] {
    bounds.compactMap { path, value in
      guard let value, value < minimum else { return nil }
      return minimum == 0
        ? .negativeBound(at: path, found: value)
        : .notPositive(at: path, found: value)
    }
  }
}

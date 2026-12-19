extension V1Loader {
  /// `[general] sessions.label_from`: the variables a session's label is read
  /// from. A name that could not be an environment variable is refused, because
  /// a label read from nowhere would quietly file every session by process.
  static func sessionLabels(
    in general: [String: ConfigValue],
    refusing refusals: inout [Refusal],
  ) -> [String] {
    let names = general["sessions"]?.table?["label_from"]?.strings ?? []
    if names.contains(where: { !EnvironmentVariableName.isValid($0) }) {
      refusals.append(.invalidEnvironmentVariable(at: "general.sessions.label_from"))
    }
    return names
  }
}

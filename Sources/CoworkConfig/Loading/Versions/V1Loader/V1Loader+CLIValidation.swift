extension V1Loader {
  // @use-case:config.allowed-models.a-cli-model-allow-list-is-validated#code
  static func allowedModelRefusals(
    _ row: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    guard let models = row["allowed_models"]?.strings else { return [] }
    let key = "\(path).allowed_models"
    var found: [Refusal] = []
    if models.isEmpty || models.contains(where: \.isEmpty) {
      found.append(.emptyListOrElement(at: key))
    }
    if Set(models).count != models.count {
      found.append(.duplicateElements(at: key))
    }
    if row["model_args"] == nil {
      found.append(.requires(at: key, other: "model_args"))
    }
    return found
  }

  // @use-case:end config.allowed-models.a-cli-model-allow-list-is-validated#code

  /// Lists that must carry their token somewhere.
  static func tokenRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    let carried = [
      ("model_args", "{model}"), ("effort_args", "{effort}"), ("workspace_args", "{workspace}"),
      ("resume_args", "{resume}"), ("standing_args", "{standing_file}"), (
        "mcp_args",
        "{mcp_config}",
      ),
    ]
    return carried.compactMap { key, token in
      guard let list = row[key]?.strings, !list.contains(where: { $0.contains(token) }) else {
        return nil
      }
      return .tokenMissing(at: "\(path).\(key)", token: token)
    }
  }

  /// Keys that need another beside them, or cannot sit beside another.
  static func companionRefusals(
    _ row: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    var found: [Refusal] = []
    let needs = [
      ("resume_args", "continuation_field"), ("standing_args", "standing_file"),
      ("mcp_file", "mcp_file_format"),
    ]
    for (key, other) in needs where row[key] != nil && row[other] == nil {
      found.append(.requires(at: "\(path).\(key)", other: other))
    }
    if row["mcp_file"] != nil, row["mcp_args"] != nil {
      found.append(.conflicts(at: "\(path).mcp_file", with: "mcp_args"))
    }
    return found
  }
}

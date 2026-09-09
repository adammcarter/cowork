enum LegacyTranslation {
  static func translate(_ document: [String: ConfigValue]) -> [String: ConfigValue] {
    guard document["schema"] == nil || document["schema"] == .integer(1) else { return document }
    var result = document
    result["schema"] = .integer(1)
    if let clis = document["cli"]?.table {
      result["cli"] = .table(clis.mapValues { value in
        guard var row = value.table else { return value }
        if let destination = row.removeValue(forKey: "credential_env") {
          row["credential_destination"] = destination
        }
        if row["output"] == nil {
          row["output"] = .string("raw")
        }
        if row["verdict"] == nil {
          row["verdict"] = .string("exit_code")
        }
        return .table(row)
      })
    }
    return result
  }

  static func unsupported(in document: [String: ConfigValue]) -> [Refusal] {
    let keys: Set = [
      "declare_args",
      "prepend_exe_dir_to_path",
      "output_field",
      "stop_reason_field",
      "idle_seconds",
      "stop_reason",
    ]
    var found: [Refusal] = []
    for (name, value) in (document["cli"]?.table ?? [:]).sorted(by: { $0.key < $1.key }) {
      guard let row = value.table else { continue }
      if let destination = row["credential_env"] {
        let path = "cli.\(name).credential_env"
        if row["credential_destination"] != nil {
          found.append(.conflicts(at: path, with: "credential_destination"))
        }
        if let variable = destination.string {
          if !EnvironmentVariableName.isValid(variable) {
            found.append(.invalidEnvironmentVariable(at: path))
          } else if ProtectedVariables.isProtected(variable) {
            found.append(.protectedVariable(at: path))
          }
        } else {
          found.append(.wrongType(at: path, wanted: .string, found: destination.described))
        }
      }
      for key in row.keys.sorted() where keys.contains(key) {
        found.append(.unsupported(at: "cli.\(name).\(key)"))
      }
      if row["verdict"]?.string == "stop_reason" {
        found.append(.unsupported(at: "cli.\(name).verdict.stop_reason"))
      }
    }
    return found
  }
}

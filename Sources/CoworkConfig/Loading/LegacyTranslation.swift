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
    let translatable = document["schema"] == nil || document["schema"] == .integer(1)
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
      // Output and verdict have one obvious legacy meaning and are filled in.
      // The approval posture has none: only the row's author knows what its
      // flags buy, so a legacy row is told what to add rather than given one.
      //
      // Only for a document this translation would actually touch: a file
      // naming a version cowork does not know is refused by its version, and a
      // missing key in it is a fact about a schema nobody here can read.
      if translatable, row["approval"] == nil {
        found.append(.mustDeclare(
          at: "cli.\(name).approval",
          allowed: ApprovalPosture.allCases.map(\.rawValue),
        ))
      }
    }
    return found
  }
}

extension V1Loader {
  static func cliRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    var found: [Refusal] = []
    if row["task_delivery"]?.string == "argv", !(row["args"]?.strings ?? []).contains("{task}") {
      found.append(.taskNotAWholeArgument(at: "\(path).args"))
    }
    if let destination = row["credential_destination"]?.string {
      if !EnvironmentVariableName.isValid(destination) {
        found.append(.invalidEnvironmentVariable(at: "\(path).credential_destination"))
      } else if ProtectedVariables.isProtected(destination) {
        found.append(.protectedVariable(at: "\(path).credential_destination"))
      }
      if row["credential"] == nil, (row["providers"]?.strings ?? []).isEmpty {
        found.append(.requires(
          at: "\(path).credential_destination",
          other: "credential or providers",
        ))
      }
    }
    if let session = row["session"]?.table, session["driver"] == nil,
       session["protocol"] == nil
    {
      found.append(.missingKey(at: "\(path).session.driver"))
    }
    if row["session"]?.table?["driver"]?.string == "cowork-session-v1" {
      found.append(.unsupported(at: "\(path).session.driver.cowork-session-v1"))
    }
    found += credentialRefusals(row, at: path)
    found += tokenRefusals(row, at: path)
    found += companionRefusals(row, at: path)
    if let template = row["standing_file"]?.string, StandingFileTemplate(template) == nil {
      found.append(.notAStandingFileTemplate(at: "\(path).standing_file"))
    }
    found += boundRefusals(row, at: path)
    found += environmentRefusals(row["env"]?.table ?? [:], at: "\(path).env")
    return found
  }
}

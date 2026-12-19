import CoworkFiles

extension V1Loader {
  static func cliRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    var found: [Refusal] = []
    // The program is decided HERE, once, and frozen absolute into the snapshot.
    // Validating a name and searching again at launch is not the same rule:
    // directory contents change between the two searches, so what was inspected
    // and what is launched can be different files.
    let executable = row["executable"]?.string ?? ""
    if !ExecutableImage.expandingHome(executable).hasPrefix("/") {
      found.append(.notAnAbsolutePath(at: "\(path).executable", found: executable))
    }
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
    if row["session"]?.table?["driver"]?.string == "mcp" {
      found.append(.unsupported(at: "\(path).session.driver.mcp"))
    }
    found += credentialRefusals(row, at: path)
    found += tokenRefusals(row, at: path)
    found += companionRefusals(row, at: path)
    found += variableRefusals(row, at: path)
    found += isolationRefusals(row, at: path)
    found += allowedModelRefusals(row, at: path)
    if let template = row["standing_file"]?.string, StandingFileTemplate(template) == nil {
      found.append(.notAStandingFileTemplate(at: "\(path).standing_file"))
    }
    found += boundRefusals(row, at: path)
    found += environmentRefusals(row["env"]?.table ?? [:], at: "\(path).env")
    return found
  }
}

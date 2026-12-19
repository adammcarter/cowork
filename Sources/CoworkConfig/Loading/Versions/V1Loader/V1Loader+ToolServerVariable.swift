import CoworkFiles

extension V1Loader {
  // @use-case:config.loading.a-carrier-variable-is-checked-at-start-up#code
  /// `mcp_variable` and its companions: a plain, unprotected name that no
  /// other key of the row sets, beside no other carrier, with a base that is
  /// one JSON object leaving the servers key to cowork.
  static func variableRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    let key = "\(path).mcp_variable"
    var found: [Refusal] = []
    guard let variable = row["mcp_variable"]?.string else {
      for companion in ["mcp_variable_format", "mcp_variable_base"] where row[companion] != nil {
        found.append(.requires(at: "\(path).\(companion)", other: "mcp_variable"))
      }
      return found
    }

    if row["mcp_variable_format"] == nil {
      found.append(.requires(at: key, other: "mcp_variable_format"))
    }
    for carrier in ["mcp_file", "mcp_args", "mcp_server_args", "mcp_env_args"]
      where row[carrier] != nil
    {
      found.append(.conflicts(at: key, with: carrier))
    }

    if !EnvironmentVariableName.isValid(variable) {
      found.append(.invalidEnvironmentVariable(at: key))
    } else if ProtectedVariables.isProtected(variable) {
      found.append(.protectedVariable(at: key))
    }
    found += collisions(of: variable, in: row, at: key)
    found += baseRefusals(row, at: path)
    return found
  }

  /// Another key of the row that would set the same variable.
  private static func collisions(
    of variable: String,
    in row: [String: ConfigValue],
    at key: String,
  ) -> [Refusal] {
    var found: [Refusal] = []
    if row["env"]?.table?[variable] != nil {
      found.append(.conflicts(at: key, with: "env.\(variable)"))
    }
    if row["credential_destination"]?.string == variable {
      found.append(.conflicts(at: key, with: "credential_destination"))
    }
    if row["isolate"]?.table?["var"]?.string == variable {
      found.append(.conflicts(at: key, with: "isolate.var"))
    }
    if row["isolate"]?.table?["also"]?.strings?.contains(variable) == true {
      found.append(.conflicts(at: key, with: "isolate.also"))
    }
    return found
  }

  private static func baseRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    guard let base = row["mcp_variable_base"]?.string else { return [] }
    let key = "\(path).mcp_variable_base"
    guard let object = ToolServerVariableFormat.baseObject(base) else {
      return [.notAJSONObject(at: key)]
    }
    let format = row["mcp_variable_format"]?.string
      .flatMap(ToolServerVariableFormat.init(rawValue:))
    guard let serversKey = format?.serversKey, object[serversKey] != nil else { return [] }
    return [.conflicts(at: key, with: serversKey)]
  }
  // @use-case:end config.loading.a-carrier-variable-is-checked-at-start-up#code
}

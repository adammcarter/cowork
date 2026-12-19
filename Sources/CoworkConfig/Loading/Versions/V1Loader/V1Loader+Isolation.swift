extension V1Loader {
  // @use-case:workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#load
  /// `isolate.also`: plain, unprotected names, each once, none of them the
  /// isolated variable itself.
  static func isolationRefusals(_ row: [String: ConfigValue], at path: String) -> [Refusal] {
    guard let isolate = row["isolate"]?.table,
          let also = isolate["also"]?.strings else { return [] }
    let key = "\(path).isolate.also"
    var found: [Refusal] = []
    for variable in also {
      if !EnvironmentVariableName.isValid(variable) {
        found.append(.invalidEnvironmentVariable(at: key))
      } else if ProtectedVariables.isProtected(variable) {
        found.append(.protectedVariable(at: key))
      } else if variable == isolate["var"]?.string {
        found.append(.conflicts(at: key, with: "isolate.var"))
      }
    }
    if Set(also).count != also.count {
      found.append(.duplicateElements(at: key))
    }
    return found
  }
  // @use-case:end workers.isolation.an-isolated-row-can-give-more-variables-homes-of-their-own#load
}

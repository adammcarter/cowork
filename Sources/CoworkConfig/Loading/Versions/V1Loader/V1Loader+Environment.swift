extension V1Loader {
  static func environmentRefusals(
    _ environment: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    environment.keys.sorted().compactMap { name in
      guard EnvironmentVariableName.isValid(name) else {
        return .invalidEnvironmentVariable(at: "\(path).\(name)")
      }
      if ProtectedVariables.isProtected(name) {
        return .protectedVariable(at: "\(path).\(name)")
      }
      if let value = environment[name]?.string, SecretLiteral.matches(name: name, value: value) {
        return .literalSecret(at: "\(path).\(name)")
      }
      return nil
    }
  }
}

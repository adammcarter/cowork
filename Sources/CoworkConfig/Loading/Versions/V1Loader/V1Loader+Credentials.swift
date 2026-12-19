extension V1Loader {
  static func credentialRefusals(
    _ row: [String: ConfigValue],
    at path: String,
  ) -> [Refusal] {
    guard let text = row["credential"]?.string,
          let reference = CredentialReference(reference: text),
          ProtectedVariables.isProtected(reference.variable)
    else { return [] }
    return [.protectedCredential(at: "\(path).credential", variable: reference.variable)]
  }
}

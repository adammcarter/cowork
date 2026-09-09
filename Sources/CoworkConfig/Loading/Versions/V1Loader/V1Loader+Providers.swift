extension V1Loader {
  static func provider(from row: [String: ConfigValue]) -> Provider {
    Provider(
      kind: ProviderKind(rawValue: row["kind"]?.string ?? "") ?? .openAICompatible,
      baseURL: row["base_url"]?.string ?? "",
      chatPath: row["chat_path"]?.string,
      modelsPath: row["models_path"]?.string,
      credential: row["credential"]?.string.flatMap(CredentialReference.init(reference:)),
    )
  }
}

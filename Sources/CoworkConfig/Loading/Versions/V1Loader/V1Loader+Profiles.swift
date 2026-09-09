extension V1Loader {
  static func profile(from row: [String: ConfigValue]) -> Profile {
    Profile(
      clis: row["cli"]?.strings ?? [],
      providers: row["providers"]?.strings ?? [],
      models: row["models"]?.strings ?? [],
      cliModels: (row["cli_models"]?.table ?? [:]).compactMapValues(\.strings),
    )
  }
}

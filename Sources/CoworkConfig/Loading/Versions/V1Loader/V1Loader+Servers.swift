extension V1Loader {
  static func server(from row: [String: ConfigValue]) -> ToolServer {
    ToolServer(
      command: row["command"]?.string ?? "",
      args: row["args"]?.strings ?? [],
      environment: row["env"]?.stringTable ?? [:],
    )
  }
}

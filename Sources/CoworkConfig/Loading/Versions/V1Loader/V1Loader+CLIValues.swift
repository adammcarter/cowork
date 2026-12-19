import CoworkContract
import CoworkFiles

extension V1Loader {
  static func cli(from row: [String: ConfigValue]) -> CLI {
    var cli = CLI(
      // Expanded before it is admitted, so the snapshot holds one absolute
      // pathname and nothing downstream expands the same spelling a second time.
      executable: ExecutableImage.expandingHome(row["executable"]?.string ?? ""),
      args: row["args"]?.strings ?? [],
      taskDelivery: TaskDelivery(rawValue: row["task_delivery"]?.string ?? "") ?? .argv,
      output: OutputMode(rawValue: row["output"]?.string ?? "") ?? .raw,
      verdict: VerdictRule(rawValue: row["verdict"]?.string ?? "") ?? .exitCode,
    )
    cli.approval = ApprovalPosture(rawValue: row["approval"]?.string ?? "") ?? .auto
    cli.modelArgs = row["model_args"]?.strings
    cli.allowedModels = row["allowed_models"]?.strings
    cli.effortArgs = row["effort_args"]?.strings
    cli.workspaceArgs = row["workspace_args"]?.strings
    cli.resumeArgs = row["resume_args"]?.strings
    cli.credentialEnvironment = row["credential_destination"]?.string
    cli.credential = row["credential"]?.string.flatMap(CredentialReference.init(reference:))
    cli.providers = row["providers"]?.strings ?? []
    cli.timeoutSeconds = row["timeout_seconds"]?.integer
    cli.attachment = row["workers"]?.string.flatMap(Attachment.init(rawValue:))
    cli.standingFile = row["standing_file"]?.string
    cli.standingArgs = row["standing_args"]?.strings
    cli.continuationField = row["continuation_field"]?.string
    toolServerKeys(from: row, into: &cli)
    cli.environment = row["env"]?.stringTable ?? [:]
    if let models = row["models"]?.table {
      cli.models = ModelListing(
        source: ModelListSource(rawValue: models["source"]?.string ?? "") ?? .commandOutput,
        args: models["args"]?.strings ?? [],
      )
    }
    if let isolate = row["isolate"]?.table {
      cli.isolation = Isolation(
        variable: isolate["var"]?.string ?? "",
        seed: isolate["seed"]?.string ?? "",
        also: isolate["also"]?.strings ?? [],
      )
    }
    if let session = row["session"]?.table {
      cli.session = Session(
        protocolName: SessionProtocol(rawValue: session["protocol"]?.string ?? "") ?? .streamJSON,
        args: session["args"]?.strings ?? row["args"]?.strings ?? [],
        resumeArgs: session["resume_args"]?.strings,
        driver: session["driver"]?.string,
        turnSeconds: session["turn_seconds"]?.integer,
        inputWaitSeconds: session["input_wait_seconds"]?.integer,
        totalSeconds: session["total_seconds"]?.integer,
      )
    }
    return cli
  }

  /// The keys that say how this row's program is handed tool servers.
  private static func toolServerKeys(from row: [String: ConfigValue], into cli: inout CLI) {
    cli.mcpArgs = row["mcp_args"]?.strings
    cli.mcpServerArgs = row["mcp_server_args"]?.strings
    cli.mcpEnvArgs = row["mcp_env_args"]?.strings
    cli.mcpFile = row["mcp_file"]?.string
    cli.mcpFileFormat = row["mcp_file_format"]?.string.flatMap(ToolServerFileFormat.init(rawValue:))
    cli.mcpProtocol = row["mcp_protocol"]?.string
    cli.mcpVariable = row["mcp_variable"]?.string
    cli.mcpVariableFormat = row["mcp_variable_format"]?.string
      .flatMap(ToolServerVariableFormat.init(rawValue:))
    cli.mcpVariableBase = row["mcp_variable_base"]?.string
  }
}

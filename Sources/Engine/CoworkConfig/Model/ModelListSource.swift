/// How a CLI row lists its models.
public enum ModelListSource: String, Equatable, Sendable {
  case commandOutput = "command_output"
  case stdioJSONRPCModelList = "stdio_jsonrpc_model_list"
}

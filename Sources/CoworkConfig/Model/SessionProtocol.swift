/// How turns are exchanged with a long-lived worker.
public enum SessionProtocol: String, Equatable, Sendable, CaseIterable {
  case streamJSON = "stream_json"
  case mcp
  case acp
}

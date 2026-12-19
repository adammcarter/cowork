import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#tool-server-refusal-word
extension ToolServerRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .notDeclared: .refused("tool_server.not_declared")
    case .namedTwice: .refused("tool_server.named_twice")
    case .rowTakesNoServers: .refused("tool_server.row_takes_none")
    case .fileNeedsAProvisionedWorkspace: .refused("tool_server.file_needs_workspace")
    case .protectedOverride: .refused("tool_server.protected_override")
    case .invalidOverride: .refused("tool_server.invalid_override")
    case .unusableVariable: .refused("tool_server.unusable_variable")
    }
  }

  public var detail: String? {
    switch self {
    case let .notDeclared(server), let .namedTwice(server): server
    case .rowTakesNoServers: nil
    case let .fileNeedsAProvisionedWorkspace(file): file
    case let .unusableVariable(variable): variable
    case let .protectedOverride(server, variable), let .invalidOverride(server, variable):
      "\(server): \(variable)"
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#tool-server-refusal-word

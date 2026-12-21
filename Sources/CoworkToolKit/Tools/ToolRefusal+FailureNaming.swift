import CoworkFailures

// @use-case:tools.rendering.a-tool-refusal-says-a-typed-word#tool-refusal-words
extension ToolRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .workspaceUnsupported: .refused("workspace.unsupported")
    case .standingEmpty: .refused("standing.empty")
    case .standingTooLarge: .refused("standing.too-large")
    case .argumentsNotObject: .refused("arguments.not_object")
    case .argumentUndeclared: .refused("argument.undeclared")
    case .argumentMissing: .refused("argument.missing")
    case .argumentNotString: .refused("argument.not_string")
    case .argumentNotBoundedText: .refused("argument.not_bounded_text")
    case .argumentNotCounter: .refused("argument.not_a_counter")
    case .argumentNotChoice: .refused("argument.not_a_choice")
    case .argumentNotArray: .refused("argument.not_an_array")
    case .argumentNotStrings: .refused("argument.not_strings")
    case .scopeRequired: .refused("scope.required")
    case .filterTaskSize: .refused("filter.task_size")
    case .filterWorkspaceTooLong: .refused("filter.workspace_too_long")
    case .filterWorkspaceNotStored: .refused("filter.workspace_not_stored")
    case .filterStateUnknown: .refused("filter.state_unknown")
    case .detailUnknown: .refused("detail.unknown")
    case .detailNumberStray: .refused("detail.stray_number")
    case .detailNumberMissing: .refused("detail.number_missing")
    case .messageUnknown: .refused("message.unknown")
    case .questionUnknown: .refused("question.unknown")
    case .toolUnknown: .refused("tool.unknown")
    case .backendModelEmpty: .refused("backend.model_empty")
    case .backendRowEmpty: .refused("backend.row_empty")
    case .workspaceRequired: .refused("workspace.required")
    case .interactiveNotBoolean: .refused("interactive.not_boolean")
    case .workersUnknown: .refused("workers.unknown")
    case .teardownInvalid: .refused("teardown.invalid")
    case .acknowledgementIncomplete: .refused("acknowledgement.incomplete")
    case .toolServersNotArray: .refused("tool_server.list_not_array")
    case .toolServerNameEmpty: .refused("tool_server.name_empty")
    case .toolServerCommandRefused: .refused("tool_server.command_refused")
    case .toolServerEnvNotObject: .refused("tool_server.env_not_object")
    case .toolServerEnvNotStrings: .refused("tool_server.env_not_strings")
    case .outputSourceInvalid: .refused("output.source_invalid")
    case .outputViewInvalid: .refused("output.view_invalid")
    case .outputEndWithCursor: .refused("output.end_with_cursor")
    case .outputMaxBytesInvalid: .refused("output.max_bytes_invalid")
    case .showedNegativeCount: .refused("showed.negative_count")
    case .questionNotPublished: .refused("question.not_published")
    case .replyAmbiguous: .refused("reply.ambiguous")
    case .finishTooLarge: .refused("finish.too_large")
    case .finishOutcomeInvalid: .refused("finish.outcome_invalid")
    case .finishDeliverablesInvalid: .refused("finish.deliverables_invalid")
    case .finishDeliverableInvalid: .refused("finish.deliverable_invalid")
    }
  }
}

// @use-case:end tools.rendering.a-tool-refusal-says-a-typed-word#tool-refusal-words

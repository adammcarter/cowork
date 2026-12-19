extension ExpectedFailureWords {
  static let choices: [String: [String: Expected]] = [
    "ChoiceRefusal": [
      // Each forwards its sample's inner word.
      "route": refused("backend.model_not_allowed", text: true),
      "isolation": fault("isolation.prepare_failed", text: true),
      "home": fault("isolation.home_untrusted"),
      "interactive": refused("interactive.unknown_driver", text: true),
      "teardown": refused("teardown.ending_unknown", text: true),
      "request": refused("approval.bypass_not_requested"),
      "plan": refused("executable.not_absolute", text: true),
      "session": fault("session.journal_unavailable"),
      "provider": refused("provider.workspace_refused"),
    ],
    "IsolationRefusal": [
      "seedUntrusted": refused("isolation.seed_untrusted"),
      "seedOversized": refused("isolation.seed_oversized"),
      "configurationRemoved": refused("isolation.configuration_removed"),
      "invalidVariable": refused("isolation.invalid_variable"),
      "identityUnavailable": fault("isolation.identity_unavailable"),
      "prepareFailed": fault("isolation.prepare_failed", text: true),
    ],
    "IsolatedHomeRefusal": [
      "recordsUnavailable": fault("isolation.records_unavailable"),
      "identityUnreadable": fault("isolation.identity_unreadable"),
      "homeUntrusted": fault("isolation.home_untrusted"),
      "cleanupUnreadable": fault("isolation.cleanup_unreadable"),
      "cleanupUntrusted": fault("isolation.cleanup_untrusted"),
      "seedCopyFailed": fault("isolation.seed_copy_failed"),
    ],
    "InteractiveRefusal": [
      "noDriver": refused("interactive.no_driver"),
      "unknownDriver": refused("interactive.unknown_driver", text: true),
      "conflictingDriver": refused("interactive.conflicting_driver", text: true),
      "resumeUnavailable": refused("interactive.resume_unavailable"),
      "resumeOrToolServersUnsupported": refused(
        "interactive.acp_resume_or_tool_servers_unsupported",
      ),
    ],
    "TeardownRefusal": [
      "needsProvisionedWorkspace": refused("teardown.needs_provisioned_workspace"),
      "commandEmpty": refused("teardown.command_empty"),
      "executableNotAbsolute": refused("teardown.executable_not_absolute"),
      "unrepresentableArgument": refused("teardown.unrepresentable_argument"),
      "argumentEntanglesWorkspace": refused("teardown.argument_entangles_workspace"),
      "endingNotTerminal": refused("teardown.ending_not_terminal", text: true),
      "endingUnknown": refused("teardown.ending_unknown", text: true),
      "endingDuplicated": refused("teardown.ending_duplicated", text: true),
      "endingsMustIncludeSucceeded": refused("teardown.endings_must_include_succeeded"),
    ],
    "RequestRefusal": [
      "tagTooLong": refused("tag.too_long"),
      "blankTag": refused("tag.blank"),
      "duplicateTag": refused("tag.duplicate"),
      "detachedConversation": refused("request.detached_conversation"),
      "bypassNotRequested": refused("approval.bypass_not_requested"),
      "bypassNotDeclared": refused("approval.bypass_not_declared"),
    ],
    "PlanRefusal": [
      "executableNotAbsolute": refused("executable.not_absolute", text: true),
      "verdictRuleUnsupported": refused("verdict.stop_reason_unsupported"),
      "standingTextMissing": refused("standing.text_missing"),
      "workspaceProvisioningUnavailable": fault("workspace.provisioning_unavailable"),
      "detachedOutputUnavailable": fault("detached.output_unavailable"),
    ],
    "SessionStartRefusal": [
      "journalDirectoryUnavailable": fault("session.journal_directory_unavailable"),
      "journalUnavailable": fault("session.journal_unavailable"),
      "acpInitialization": fault("session.acp_initialization"),
    ],
    "ProviderRefusal": [
      "unsupportedLaunchChoice": refused("provider.unsupported_launch_choice"),
      "workspaceRefused": refused("provider.workspace_refused"),
      "recordCreateFailed": fault("provider.record_create_failed"),
      "outputCreateFailed": fault("provider.output_create_failed"),
      "providerMismatch": refused("backend.provider_mismatch"),
    ],
  ]
}

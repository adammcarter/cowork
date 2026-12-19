extension ExpectedFailureWords {
  static let engine: [String: [String: Expected]] = [
    "SpawnFailure": [
      "noSuchExecutable": fault("spawn.no_such_executable", text: true),
      "imageNotAbsolute": fault("spawn.image_not_absolute", text: true),
      "noSuchDirectory": fault("spawn.no_such_directory", text: true),
      "failed": fault("spawn.failed", text: true),
    ],
    "ToolServerRefusal": [
      "notDeclared": refused("tool_server.not_declared", text: true),
      "namedTwice": refused("tool_server.named_twice", text: true),
      "rowTakesNoServers": refused("tool_server.row_takes_none"),
      "fileNeedsAProvisionedWorkspace": refused("tool_server.file_needs_workspace", text: true),
      "protectedOverride": refused("tool_server.protected_override", text: true),
      "invalidOverride": refused("tool_server.invalid_override", text: true),
      "unusableVariable": refused("tool_server.unusable_variable", text: true),
    ],
    "InputFailure": [
      "closed": refused("input.closed"),
      "busy": refused("input.busy"),
      "failed": fault("input.failed"),
    ],
    "EnvironmentRefusal": [
      "credentialUnavailable": fault("credential_unavailable", text: true),
      // Forwards its sample's inner fault: CredentialSourceFault.unreadable.
      "credentialSource": fault("credential_source", text: true),
      "protectedVariable": refused("environment.protected_variable", text: true),
      "invalidVariable": refused("environment.invalid_variable", text: true),
      "providerNotFronted": refused("backend.provider_not_fronted", text: true),
      "unknownProvider": refused("backend.unavailable", text: true),
    ],
    "SessionDriverFailure": [
      "journalUnavailable": fault("session.journal_unavailable"),
      "journalOversized": fault("session.journal_oversized"),
      "frameOversized": fault("session.frame_oversized"),
      "invalidFrame": fault("session.invalid_frame"),
      "incompatibleVersion": fault("session.acp_version"),
      "invalidSession": fault("session.acp_session"),
      "remoteError": fault("session.acp_error"),
      "inputUnavailable": fault("session.input_unavailable"),
    ],
    "SettlementFault": [
      "ending": fault("settlement.ending_unrecorded", text: true),
      "output": fault("settlement.output_unsealed", text: true),
      "completion": fault("settlement.completion_unrecorded", text: true),
      "cleanup": fault("settlement.cleanup_failed", text: true),
      "persisted": fault("settlement.faulted", text: true),
    ],
    "LaunchRefusal": [
      // The four pass-throughs forward their samples' inner words:
      // InvocationRefusal.emptyTask, EnvironmentRefusal.invalidVariable,
      // ToolServerRefusal.notDeclared and SpawnFailure.failed.
      "invocation": refused("invocation.empty_task"),
      "environment": refused("environment.invalid_variable", text: true),
      "toolServers": refused("tool_server.not_declared", text: true),
      "spawn": fault("spawn.failed", text: true),
      "unwritable": fault("launch.unwritable", text: true),
      "noSuchRow": refused("backend.unknown", text: true),
      // Forwards its sample's inner word: PlanRefusal.executableNotAbsolute.
      "choice": refused("executable.not_absolute", text: true),
      "executableReplaced": fault("executable_replaced", text: true),
    ],
    "InvocationRefusal": [
      "rowTakesNoModel": refused("invocation.row_takes_no_model"),
      "rowTakesNoStanding": refused("invocation.row_takes_no_standing"),
      "standingFileNotATemplate": refused("invocation.standing_file_not_a_template"),
      "standingCarrierUnavailable": refused("invocation.standing_carrier_unavailable"),
      "rowTakesNoEffort": refused("invocation.row_takes_no_effort"),
      "rowCannotResume": refused("invocation.row_cannot_resume"),
      "emptyTask": refused("invocation.empty_task"),
    ],
    "SystemProcessDiscovery.ScanFailed": [
      "whole": fault("process.scan_failed"),
    ],
    "LedgerFailure": [
      "invalidID": refused("dispatch.invalid_id"),
      "notFound": refused("dispatch.not_found"),
      // Forwards its sample's inner failure: RecordStoreFailure.unwritable.
      "storage": fault("unwritable", text: true),
      "invalidLimit": refused("list.invalid_limit"),
      "invalidOffset": refused("list.invalid_offset"),
    ],
    "BackendFailure": [
      "unknownBackend": refused("backend.unknown"),
      "modelsUnavailable": fault("backend.models_unavailable"),
      "proofUnavailable": fault("backend.proof_unavailable"),
      "credentialUnavailable": fault("credential_unavailable"),
      "credentialSource": fault("credential_source"),
      "malformedBody": fault("malformed_body"),
      "incompleteListing": fault("incomplete_listing"),
      "responseTooLarge": fault("response_too_large"),
      "timeout": fault("timeout"),
      "cancelled": fault("cancelled"),
      "notStarted": fault("not_started"),
      "noAnswer": fault("no_answer"),
      "commandFailed": fault("command_failed"),
      "httpError": fault("http_error"),
      "invalidEndpoint": fault("invalid_endpoint"),
      "workspaceFailed": fault("workspace_failed"),
      "cleanupFailed": fault("cleanup_failed"),
    ],
  ]
}

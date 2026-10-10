/// Backend-authored reasons on Codex's declined command items, not words to
/// search for in command output. A declined item can also be a setup error.
///
/// Source: codex-cli 0.155.1 tools/{approvals,sandboxing,orchestrator,events}.rs
/// and exec_policy.rs. Fixtures/Denials/README.md records the source links and
/// the wire format's limits. Unknown reasons are left in the transcript.
enum DenialVocabulary {
  private static let codexRefusals: Set<String> = [
    "rejected by user",
    "exec command rejected by user",
    "rejected by configuration",
    "automatic approval review denied the action",
    "approval policy disallowed sandbox approval prompt",
    "approval required by policy, but AskForApproval is set to Never",
    "approval required by policy, but AskForApproval::Granular.sandbox_approval is false",
    "approval required by policy rule, but AskForApproval::Granular.rules is false",
    "attachment-owned network policy cannot be bypassed by sandbox escalation",
  ]

  static func namesCodexRefusal(_ reason: String) -> Bool {
    // exec_policy wraps policy refusals, including custom rule justifications,
    // in a backtick-quoted command followed by `rejected:`.
    codexRefusals.contains(reason)
      || (reason.hasPrefix("`") && reason.contains("` rejected: "))
  }
}

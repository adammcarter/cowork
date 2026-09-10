/// The words the two shipped CLIs use when they refuse a tool, and nothing
/// wider.
///
/// Taken from the programs themselves rather than from memory: a claude
/// stream-json run captured 2026-09-09 tags a refused tool result with
/// `non_execution_kind: "permission-rule"` and repeats it in the closing
/// `permission_denials` array; codex's own binary carries the strings
/// `sandbox_denied`, `approval_denied`, `approval_aborted`, `policy_forbidden`,
/// "writing is blocked by read-only sandbox; rejected by user approval
/// settings", "execution forbidden by policy" and "User denied execution".
///
/// A match is only ever consulted about a tool action the stream ALREADY said
/// failed, so an ordinary failure — a non-zero exit, a missing file, a failing
/// test — never reaches it. An exit status on its own is never asked.
enum DenialVocabulary {
  private static let words = [
    "permission",
    "approval",
    "sandbox",
    "denied",
    "not permitted",
    "forbidden",
    "not allowed",
  ]

  static func names(_ text: String) -> Bool {
    let lowered = text.lowercased()
    return words.contains { lowered.contains($0) }
  }
}

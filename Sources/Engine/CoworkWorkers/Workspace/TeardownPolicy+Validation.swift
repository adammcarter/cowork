import CoworkRecords

public extension TeardownPolicy {
  func validate(provisioned: Bool) throws(LaunchRefusal) {
    guard provisioned else { throw .invalidChoice("teardownNeedsProvisionedWorkspace") }
    guard let image = command.first else { throw .invalidChoice("teardownCommandEmpty") }
    guard image.hasPrefix("/") else { throw .invalidChoice("teardownExecutableNotAbsolute") }
    guard !(command + (on ?? [])).contains(where: { $0.contains("\u{0}") }) else {
      throw .invalidChoice("unrepresentableArgument")
    }
    guard !command.contains(where: { $0.contains("{workspace}") && $0 != "{workspace}" }) else {
      throw .invalidChoice("teardownArgumentEntanglesWorkspace")
    }
    try validateEndings()
  }

  private func validateEndings() throws(LaunchRefusal) {
    guard let on else { return }
    let terminal = ["succeeded", "failed", "cancelled", "needs_input", "blocked", "timed_out"]
    var seen: Set<String> = []
    for word in on {
      guard word != "running" else { throw .invalidChoice("teardownEndingNotTerminal: \(word)") }
      guard terminal.contains(word) else { throw .invalidChoice("teardownEndingUnknown: \(word)") }
      guard seen.insert(word).inserted else {
        throw .invalidChoice("teardownEndingDuplicated: \(word)")
      }
    }
    guard seen.contains("succeeded")
    else { throw .invalidChoice("teardownEndingsMustIncludeSucceeded") }
  }
}

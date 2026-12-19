public extension TeardownPolicy {
  func validate(provisioned: Bool) throws(TeardownRefusal) {
    guard provisioned else { throw .needsProvisionedWorkspace }
    guard let image = command.first else { throw .commandEmpty }
    guard image.hasPrefix("/") else { throw .executableNotAbsolute }
    guard !(command + (on ?? [])).contains(where: { $0.contains("\u{0}") }) else {
      throw .unrepresentableArgument
    }
    guard !command.contains(where: { $0.contains("{workspace}") && $0 != "{workspace}" }) else {
      throw .argumentEntanglesWorkspace
    }
    try validateEndings()
  }

  private func validateEndings() throws(TeardownRefusal) {
    guard let on else { return }
    let terminal = ["succeeded", "failed", "cancelled", "needs_input", "blocked", "timed_out"]
    var seen: Set<String> = []
    for word in on {
      guard word != "running" else { throw .endingNotTerminal(word) }
      guard terminal.contains(word) else { throw .endingUnknown(word) }
      guard seen.insert(word).inserted else {
        throw .endingDuplicated(word)
      }
    }
    guard seen.contains("succeeded")
    else { throw .endingsMustIncludeSucceeded }
  }
}

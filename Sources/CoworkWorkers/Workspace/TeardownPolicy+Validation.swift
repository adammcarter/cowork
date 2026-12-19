import CoworkContract
import CoworkRecords

public extension TeardownPolicy {
  func validate(provisioned: Bool) throws(LaunchRefusal) {
    guard provisioned else { throw .choice(.teardown(.needsProvisionedWorkspace)) }
    guard let image = command.first else { throw .choice(.teardown(.commandEmpty)) }
    guard image.hasPrefix("/") else { throw .choice(.teardown(.executableNotAbsolute)) }
    guard !(command + (on ?? [])).contains(where: { $0.contains("\u{0}") }) else {
      throw .choice(.teardown(.unrepresentableArgument))
    }
    guard !command.contains(where: { $0.contains("{workspace}") && $0 != "{workspace}" }) else {
      throw .choice(.teardown(.argumentEntanglesWorkspace))
    }
    try validateEndings()
  }

  private func validateEndings() throws(LaunchRefusal) {
    guard let on else { return }
    let terminal = ["succeeded", "failed", "cancelled", "needs_input", "blocked", "timed_out"]
    var seen: Set<String> = []
    for word in on {
      guard word != "running" else { throw .choice(.teardown(.endingNotTerminal(word))) }
      guard terminal.contains(word) else { throw .choice(.teardown(.endingUnknown(word))) }
      guard seen.insert(word).inserted else {
        throw .choice(.teardown(.endingDuplicated(word)))
      }
    }
    guard seen.contains("succeeded")
    else { throw .choice(.teardown(.endingsMustIncludeSucceeded)) }
  }
}

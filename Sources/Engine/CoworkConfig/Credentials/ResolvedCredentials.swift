/// The credential file first, then the process environment, as one
/// `Credentials`. The file wins so that which shell started cowork never
/// decides which key works; a fault in the file is surfaced, never swallowed
/// into "absent".
public struct ResolvedCredentials: Credentials {
  private let file: any CredentialSource
  private let environment: [String: String]

  public init(file: any CredentialSource, environment: [String: String]) {
    self.file = file
    self.environment = environment
  }

  public func value(for reference: CredentialReference) -> String? {
    if let fromFile = try? file.value(for: reference) {
      return fromFile
    }
    if let fromShell = environment[reference.variable], !fromShell.isEmpty {
      return fromShell
    }
    return nil
  }

  /// The same, but a source fault is thrown rather than hidden. The launcher
  /// asks this way, so a broken file is a refusal with its own name.
  public func resolve(_ reference: CredentialReference) throws(CredentialSourceFault) -> String? {
    if let fromFile = try file.value(for: reference) {
      return fromFile
    }
    if let fromShell = environment[reference.variable], !fromShell.isEmpty {
      return fromShell
    }
    return nil
  }
}

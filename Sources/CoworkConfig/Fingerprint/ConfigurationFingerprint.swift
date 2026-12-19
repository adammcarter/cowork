import CoworkContract
import CoworkFiles
import Foundation

/// What issued a continuation handle, measured from the same immutable
/// configuration snapshot the launcher consumes.
///
/// Three things it took adversarial review to get right, kept here so nobody
/// removes one as noise:
///
/// ```
///   executable identity     the resolved path AND a digest of its CONTENT —
///                           device, inode, size and mtime can all be restored
///                           after a rewrite, and mtime is settable by anyone
///   continuation contract   BOTH keys: `resume_args`, how the handle goes
///                           back, and `continuation_field`, where it was read
///   effective invocation    base `args`, `task_delivery`, the configured
///                           `env`, `workspace_args`, `model_args` — a row can
///                           keep everything above identical and turn
///                           MODE=resume into MODE=echo
/// ```
///
/// Configured secrets enter as COMMITMENTS and never as values: resolved bytes
/// stay out of the record and out of every diagnostic, while a rotation under an
/// unchanged name still reads as the change it is.
struct ConfigurationFingerprint: BackendFingerprinting {
  let credentials: any Credentials
  let commitment: any ValueCommitting

  func snapshot(
    _ name: String,
    in configuration: any ConfigurationDescribing,
  ) throws -> BackendSnapshot {
    guard let row = configuration.clis[name] else { throw CocoaError(.coderValueNotFound) }
    var fields: [BackendField] = [
      BackendField(name: "name", value: name),
      BackendField(name: "executable", value: row.executable),
      // A row whose image cannot be read is measured as unreadable rather than
      // skipped: two unopenable images compare equal, which is the conservative
      // answer for a follow-up that is about to fail its spawn anyway.
      BackendField(name: "executable-digest", value: row.executableDigest ?? "unreadable"),
      BackendField(name: "args", value: BackendSnapshot.list(row.args)),
      BackendField(name: "task_delivery", value: row.taskDelivery.rawValue),
      BackendField(name: "output", value: row.output.rawValue),
      BackendField(name: "verdict", value: row.verdict.rawValue),
      BackendField(name: "model_args", value: Self.list(row.modelArgs)),
      BackendField(name: "effort_args", value: Self.list(row.effortArgs)),
      BackendField(name: "workspace_args", value: Self.list(row.workspaceArgs)),
      BackendField(name: "resume_args", value: Self.list(row.resumeArgs)),
      BackendField(name: "standing_file", value: row.standingFile ?? "absent"),
      BackendField(name: "standing_args", value: Self.list(row.standingArgs)),
      // The empty spelling is the row declaring none, and it is a value like any
      // other here: a row that stopped naming a field reads its handle from
      // somewhere else now.
      BackendField(name: "continuation_field", value: row.continuationField ?? ""),
      BackendField(name: "mcp_args", value: Self.list(row.mcpArgs)),
      BackendField(name: "mcp_server_args", value: Self.list(row.mcpServerArgs)),
      BackendField(name: "mcp_env_args", value: Self.list(row.mcpEnvArgs)),
      BackendField(name: "mcp_file", value: row.mcpFile ?? "absent"),
      BackendField(name: "mcp_file_format", value: row.mcpFileFormat?.rawValue ?? "absent"),
      BackendField(name: "mcp_protocol", value: row.mcpProtocol ?? "absent"),
      BackendField(name: "mcp_variable", value: row.mcpVariable ?? "absent"),
      BackendField(name: "mcp_variable_format", value: row.mcpVariableFormat?.rawValue ?? "absent"),
      BackendField(name: "mcp_variable_base", value: row.mcpVariableBase ?? "absent"),
      BackendField(name: "timeout_seconds", value: row.timeoutSeconds.map(String.init) ?? "absent"),
      BackendField(name: "models", value: Self.models(row.models)),
      BackendField(name: "isolation", value: Self.isolation(row.isolation)),
      BackendField(name: "session", value: Self.session(row.session)),
      BackendField(
        name: "attachment",
        value: (row.attachment ?? configuration.general.attachment).rawValue,
      ),
      BackendField(name: "credential_environment", value: row.credentialEnvironment ?? "absent"),
      BackendField(name: "credential", value: row.credential?.variable ?? "absent"),
    ]
    fields += committed(row.credential, prefix: "credential")
    fields += providers(row, in: configuration)
    for key in row.environment.keys.sorted() {
      fields.append(BackendField(
        name: "env.\(key)",
        value: commitment.commitment(to: row.environment[key], named: key),
        committed: true,
      ))
    }
    return BackendSnapshot(fields: fields)
  }
}

private extension ConfigurationFingerprint {
  /// Which credential authority a run has is evidentiary, so which providers a
  /// row fronts — and the value behind each of their names — is fingerprinted.
  func providers(
    _ row: any CLIDescribing,
    in configuration: any ConfigurationDescribing,
  ) -> [BackendField] {
    var fields = [BackendField(
      name: "providers",
      value: BackendSnapshot.list(row.providers.sorted()),
    )]
    for name in row.providers.sorted() {
      guard let provider = configuration.providers[name] else {
        fields.append(BackendField(name: "provider.\(name)", value: "undeclared"))
        continue
      }
      fields.append(BackendField(name: "provider.\(name)", value: BackendSnapshot.list([
        provider.kind.rawValue,
        provider.baseURL,
        // An OMITTED key is spelled `absent`, never as an empty string: a row
        // that omits a path follows whatever the default becomes; a row spelling
        // the identical default out does not. They are different snapshots.
        provider.chatPath ?? "absent",
        provider.modelsPath ?? "absent",
        provider.credential?.variable ?? "absent",
      ])))
      fields += committed(provider.credential, prefix: "provider.\(name).credential")
    }
    return fields
  }

  /// The RESOLVED value behind a credential reference, committed to.
  ///
  /// Comparing only the reference name would miss the change the design itself
  /// calls material: one account's key at the first dispatch and another's at
  /// the follow-up. A source that is at fault answers the same as a name
  /// nothing holds — cowork did not learn a value either way, and inventing a
  /// distinction between the two would make an unreadable file a rotation.
  func committed(_ reference: CredentialReference?, prefix: String) -> [BackendField] {
    guard let reference else { return [] }
    let value: String?
    do { value = try credentials.value(for: reference) } catch { value = nil }
    return [BackendField(
      name: "\(prefix).\(reference.variable)",
      value: commitment.commitment(to: value, named: reference.variable),
      committed: true,
    )]
  }

  /// `nil` is a row declaring nothing and `[]` a row declaring an empty list;
  /// they are different rows and they measure differently.
  static func list(_ values: [String]?) -> String {
    values.map(BackendSnapshot.list) ?? "absent"
  }

  static func models(_ models: (any ModelListingDescribing)?) -> String {
    guard let models else { return "absent" }
    return BackendSnapshot.list([models.source.rawValue] + models.args)
  }

  static func isolation(_ isolation: (any IsolationDescribing)?) -> String {
    guard let isolation else { return "absent" }
    return BackendSnapshot.list([isolation.variable, isolation.seed] + isolation.also)
  }

  static func session(_ session: (any SessionDescribing)?) -> String {
    guard let session else { return "absent" }
    // Built in named steps rather than one `+` chain. `String.init` carries
    // dozens of overloads, and three of them inside a concatenation of three
    // arrays was more than the type checker would solve: Swift 6.1 and 6.2
    // both refused this file outright with "unable to type-check in
    // reasonable time", while a newer compiler happened to get through it.
    // The value is unchanged — this is a fingerprint, and a different string
    // here would make every backend look as though it had been edited.
    let seconds: [String] = [
      Self.number(session.turnSeconds),
      Self.number(session.inputWaitSeconds),
      Self.number(session.totalSeconds),
    ]
    var fields: [String] = [session.protocolName.rawValue]
    fields += session.args
    fields.append(list(session.resumeArgs))
    fields.append(session.driver ?? "absent")
    fields += seconds
    return BackendSnapshot.list(fields)
  }

  /// One spelling for an optional count, so the call sites carry no overload
  /// resolution of their own.
  private static func number(_ value: Int?) -> String {
    guard let value else { return "absent" }
    return String(value)
  }
}

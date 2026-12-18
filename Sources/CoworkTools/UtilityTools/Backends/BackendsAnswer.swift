import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport
import CoworkWorkers

enum BackendsAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try arguments.string("backend")
    let result = try await context.ask { .backends(request: $0, backend: backend) }
    guard case let .backends(listing) = result else { return WriteResult.refusal(result) }
    var fields: [String: JSON] = [
      "backends": .array(listing.rows.map(row)),
      "snapshot-on-disk": .string(listing.snapshotOnDisk),
    ]
    if let reason = listing.configurationReason {
      fields["configuration-reason"] = .string(reason)
    }
    return ToolResult(fields: .object(fields))
  }

  /// One row, layer by layer. Absent fields are absent rather than null-shaped
  /// placeholders: a key that is not there did not have an observation behind it,
  /// and `"reachability-basis": null` reads as a basis that came back empty.
  private static func row(_ row: BackendDescription) -> JSON {
    var fields: [String: JSON] = [
      "id": .string(row.id),
      "id-display": .string(row.idDisplay),
      "kind": .string(row.kind),
      "model": .string(row.model),
      "effort": .bool(row.effort),
      "tool_servers": .bool(row.toolServers),
      "model_listing": .bool(row.modelListing),
      "configuration": .string(row.configurationVerdict),
      "launch-preflight": .string(row.launchPreflight),
      "interactive": .string(row.interactive),
      "session": .string(row.session),
      "declared_servers": .array((row.declaredServers ?? []).map(JSON.string)),
      "warnings": .array((row.warnings ?? []).map(warning)),
      "truncated": .bool(row.truncated),
    ]
    fields["launch-preflight-reason"] = row.launchPreflightReason.map(JSON.string)
    fields["configuration-snapshot-revision"] = row.snapshotRevision.map(JSON.string)
    fields["standing"] = row.standing.map(JSON.bool)
    fields["standing-reason"] = row.standingReason.map(JSON.string)
    fields["endpoint"] = row.endpoint.map(JSON.string)
    fields["reachability"] = row.reachability.map(JSON.string)
    fields["reachability-basis"] = row.reachabilityBasis.map(JSON.string)
    fields["reachability-http"] = row.reachabilityHTTP.map { .integer(Int64($0)) }
    fields["reachability-fault"] = row.reachabilityFault.map(JSON.string)
    fields["reachability-observed-at"] = row.reachabilityObservedAt.map(JSON.string)
    fields["credential-reference"] = row.credentialReference.map(JSON.string)
    fields["approval"] = row.approval.map(JSON.string)
    return .object(fields)
  }

  /// A session warning: its word, and the driver beside it when the row names
  /// one.
  private static func warning(_ warning: SessionWarning) -> JSON {
    var fields: [String: JSON] = ["word": .string(warning.word.text)]
    fields["driver"] = warning.driver.map(JSON.string)
    return .object(fields)
  }
}

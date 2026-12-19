import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers

extension LaunchRequest {
  func inheriting(
    _ record: Record,
    handle: String,
    proven: Bool,
    acknowledged: BackendTransition?,
  ) -> LaunchRequest {
    let facts = record.launchFacts
    let workspace = workspaceSpecified == true ? invocation.workspace : invocation
      .workspace ?? facts?.workspace
    let lease = provisionWorkspace == true || workspaceSpecified == true || invocation
      .workspace != nil
      ? inheritedWorkspace : facts?.provisionedWorkspace
    let servers = toolServersSpecified == true || !toolServers.isEmpty ? toolServers :
      facts?.toolServers.map { ToolServerRequest(name: $0.name, environment: $0.environment) } ?? []
    return updating {
      $0.invocation = invocation.updating {
        $0.model = invocation.model ?? facts?.model
        $0.effort = invocation.effort ?? facts?.effort
        $0.workspace = workspace
        $0.resume = handle
        $0.hasStandingText = standingText != nil
      }
      $0.provider = provider ?? facts?.provider
      $0.toolServers = servers
      $0.workspaceProvisioned = lease != nil || workspaceProvisioned
      $0.tags = tags ?? []
      $0.workers = workers ?? facts.flatMap { Attachment(rawValue: $0.workers) }
      $0.attachmentProvenance = workers != nil ? .explicit : facts?.attachmentProvenance
      $0.teardown = teardown ?? (lease != nil ? facts?.teardown : nil)
      $0.inheritedStandingPresence = facts?.standingPresent
      $0.toolServersSpecified = true
      $0.inheritedIsolatedHome = facts?.isolatedHome
      $0.inheritedWorkspace = lease
      $0.predecessorInheritanceProven = proven
      $0.continuationAttempt = ContinuationAttempt(
        predecessor: record.id,
        handleSent: handle,
        acknowledged: acknowledged,
      )
      // The forfeit rides on the handle rather than being recomputed per
      // dispatch, so a fingerprint that then sits still cannot restore it: a
      // chain laundered once stays laundered.
      $0.inheritedContinuationWitness = acknowledged != nil
        || facts?.continuationWitness == .forfeited ? .forfeited : .proven
    }
  }
}

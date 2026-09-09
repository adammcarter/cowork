import CoworkConfig
import CoworkRecords
import CoworkWorkers

extension LaunchRequest {
  func inheriting(_ record: Record, handle: String, proven: Bool) -> LaunchRequest {
    let facts = record.launchFacts
    let workspace = workspaceSpecified == true ? invocation.workspace : invocation
      .workspace ?? facts?.workspace
    let lease = provisionWorkspace == true || workspaceSpecified == true || invocation
      .workspace != nil
      ? inheritedWorkspace : facts?.provisionedWorkspace
    let servers = toolServersSpecified == true || !toolServers.isEmpty ? toolServers :
      facts?.toolServers.map { ToolServerRequest(name: $0.name, environment: $0.environment) } ?? []
    return LaunchRequest(
      id: id,
      intent: intent,
      origin: origin,
      invocation: InvocationRequest(
        task: invocation.task,
        model: invocation.model ?? facts?.model,
        effort: invocation.effort ?? facts?.effort,
        workspace: workspace,
        resume: handle,
        hasStandingText: standingText != nil,
        fallbackWorkingDirectory: invocation.fallbackWorkingDirectory,
      ),
      provider: provider ?? facts?.provider,
      toolServers: servers,
      standingText: standingText,
      workspaceProvisioned: lease != nil || workspaceProvisioned,
      conversation: conversation,
      tags: tags ?? [],
      workers: workers ?? facts.flatMap { Attachment(rawValue: $0.workers) },
      attachmentProvenance: workers != nil ? .explicit : facts?.attachmentProvenance,
      teardown: teardown ?? (lease != nil ? facts?.teardown : nil),
      provisionWorkspace: provisionWorkspace,
      acknowledgeChangedBackend: acknowledgeChangedBackend,
      inheritedStandingPresence: facts?.standingPresent,
      toolServersSpecified: true,
      inheritedIsolatedHome: facts?.isolatedHome,
      inheritedWorkspace: lease,
      workspaceSpecified: workspaceSpecified,
      requireProvenInheritance: requireProvenInheritance,
      predecessorInheritanceProven: proven,
    )
  }
}
